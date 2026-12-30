import AppKit
import Libmpv
import Synchronization

/// The layer mpv draws into.
///
/// mpv reads `drawableSize` when it reconfigures its output, but MoltenVK underneath it follows the
/// layer's size on every frame. Changing the size directly means several frames drawn at one size
/// onto a surface of another. So a new size is parked, and applied when mpv itself comes to read it.
nonisolated final class MPVLayer: CAMetalLayer {
    private struct State {
        /// The resolution mpv is drawing at, whatever size the layer is on screen.
        var drawn = CGSize.zero
        var parked: CGSize?
        var callers: [UInt: Int] = [:]
    }
    private let state = Mutex(State())
    /// Only touched on the main thread.
    private var isPlacing = false

    var hasParkedSize: Bool { state.withLock { $0.parked != nil } }
    func park(_ size: CGSize) { state.withLock { $0.parked = size == $0.drawn ? nil : size } }

    /// In case mpv never came to read it.
    func applyParkedSize() { if let size = state.withLock({ $0.parked }) { drawableSize = size } }

    /// Moves the layer without changing its resolution: the current picture is scaled to fit.
    func place(in bounds: CGRect, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Changing the frame also resets the drawable size, so ignore that and put it back.
        isPlacing = true
        contentsScale = scale
        frame = bounds
        isPlacing = false
        let drawn = state.withLock { $0.drawn }
        if drawn != .zero { super.drawableSize = drawn }
        CATransaction.commit()
    }

    /// Per-frame reads come from the same place thousands of times; mpv's own is rare.
    private func isReconfiguring() -> Bool {
        var frames = [UnsafeMutableRawPointer?](repeating: nil, count: 4)
        let depth = backtrace(&frames, 4)
        // 0 is this function, 1 the getter, 2 its Objective-C entry point, 3 the caller.
        guard depth == 4, let caller = frames[3].map({ UInt(bitPattern: $0) }) else { return false }
        return state.withLock { state in
            let count = state.callers[caller, default: 0] + 1
            state.callers[caller] = count
            return count * 4 < state.callers.values.max() ?? 0
        }
    }

    override var drawableSize: CGSize {
        get {
            if !Thread.isMainThread, isReconfiguring() { applyParkedSize() }
            return state.withLock { $0.drawn }
        }
        set {
            // MoltenVK briefly sets a 1×1 drawable to force a present, which shows as flicker.
            guard newValue.width > 1, newValue.height > 1, !(Thread.isMainThread && isPlacing) else { return }
            state.withLock { $0.drawn = newValue; $0.parked = nil }
            super.drawableSize = newValue
        }
    }

    // MoltenVK works out its surface size from the bounds, so off the main thread they describe
    // the picture being drawn, not the layer's place on screen.
    override var bounds: CGRect {
        get {
            if Thread.isMainThread { return super.bounds }
            let drawn = state.withLock { $0.drawn }, scale = max(1, contentsScale)
            return drawn == .zero ? super.bounds : CGRect(x: 0, y: 0, width: drawn.width / scale, height: drawn.height / scale)
        }
        set { super.bounds = newValue }
    }

    // The host view decides how the picture is scaled.
    override var contentsGravity: CALayerContentsGravity {
        get { super.contentsGravity }
        set { if Thread.isMainThread { super.contentsGravity = newValue } }
    }

    // EDR only switches on when this is set from the main thread; mpv sets it from its own.
    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread { applyEDR(newValue); return }
            nonisolated(unsafe) let layer = self
            DispatchQueue.main.async { layer.applyEDR(newValue) }
        }
    }

    private func applyEDR(_ on: Bool) { super.wantsExtendedDynamicRangeContent = on }
}

nonisolated struct MPVTrack: Sendable, Identifiable {
    var id: Int
    var type: String
    var title: String?
    var lang: String?
    var selected: Bool
    var external: Bool?
    var externalFilename: String?
    var ffIndex: Int?
    var codec: String?

    // Copy just the fields we use while the property-change event still owns its node.
    init?(_ node: mpv_node) {
        guard node.format == MPV_FORMAT_NODE_MAP, let map = node.u.list?.pointee else { return nil }
        var fields: [String: mpv_node] = [:]
        for n in 0..<Int(map.num) {
            if let key = map.keys[n] { fields[String(cString: key)] = map.values[n] }
        }
        func string(_ key: String) -> String? {
            guard let field = fields[key], field.format == MPV_FORMAT_STRING, let raw = field.u.string else { return nil }
            return String(cString: raw)
        }
        func number(_ key: String) -> Int? {
            guard let field = fields[key], field.format == MPV_FORMAT_INT64 else { return nil }
            return Int(exactly: field.u.int64)
        }
        func flag(_ key: String) -> Bool {
            guard let field = fields[key], field.format == MPV_FORMAT_FLAG else { return false }
            return field.u.flag != 0
        }
        guard let id = number("id"), let type = string("type") else { return nil }
        self.id = id; self.type = type
        lang = string("lang"); title = string("title"); selected = flag("selected"); codec = string("codec")
        external = flag("external"); externalFilename = string("external-filename"); ffIndex = number("ff-index")
    }
}

nonisolated enum MPVEvent: Sendable {
    case time(Double), duration(Double), paused(Bool), buffering(Bool), cached(Double)
    case tracks([MPVTrack]), size(CGSize), loaded, ended, failed(String)
}

/// Owns one libmpv instance. libmpv's client API is thread-safe; the handle is only
/// destroyed on `queue`, after the wakeup callback is removed.
nonisolated final class MPVCore: @unchecked Sendable {
    let layer = MPVLayer()
    private var handle: OpaquePointer?
    /// Only touched from the main thread, by the view that hosts the layer.
    private var isTrimmed = false
    private let queue = DispatchQueue(label: "app.foyer.mpv", qos: .userInitiated)
    private let deliver: @Sendable (MPVEvent) -> Void

    init(options: [String: String], deliver: @escaping @Sendable (MPVEvent) -> Void) {
        self.deliver = deliver
        layer.framebufferOnly = true
        layer.backgroundColor = .black
        guard let mpv = mpv_create() else { return }
        handle = mpv
        #if DEBUG
        if options["msg-level"] != "all=no" { mpv_request_log_messages(mpv, "warn") }
        #endif
        var wid = Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
        mpv_set_option(mpv, "wid", MPV_FORMAT_INT64, &wid)
        let base = [
            "vo": "gpu-next", "gpu-api": "vulkan", "gpu-context": "moltenvk", "hwdec": "videotoolbox",
            "keep-open": "yes", "idle": "yes", "ytdl": "no", "osc": "no", "osd-level": "0", "input-default-bindings": "no",
            "config": "no", "load-scripts": "no", "load-auto-profiles": "no",
            "load-console": "no", "load-stats-overlay": "no", "load-context-menu": "no", "load-select": "no",
            "input-vo-keyboard": "no", "input-media-keys": "no", "sub-auto": "no", "audio-client-name": "Foyer",
            "cache": "yes", "demuxer-max-bytes": "256MiB", "demuxer-max-back-bytes": "96MiB", "network-timeout": "30",
            "audio-channels": "auto-safe", "screenshot-format": "png",
        ]
        for (key, value) in base.merging(options, uniquingKeysWith: { $1 }) {
            let status = mpv_set_option_string(mpv, key, value)
            if status < 0 { NSLog("mpv option %@=%@: %s", key, value, mpv_error_string(status)) }
        }
        guard mpv_initialize(mpv) >= 0 else { mpv_destroy(mpv); handle = nil; return }

        for (name, format) in [("time-pos", MPV_FORMAT_DOUBLE), ("duration", MPV_FORMAT_DOUBLE), ("pause", MPV_FORMAT_FLAG),
                               ("paused-for-cache", MPV_FORMAT_FLAG), ("seeking", MPV_FORMAT_FLAG), ("eof-reached", MPV_FORMAT_FLAG),
                               ("demuxer-cache-time", MPV_FORMAT_DOUBLE), ("track-list", MPV_FORMAT_NODE), ("dwidth", MPV_FORMAT_INT64)] {
            mpv_observe_property(mpv, 0, name, format)
        }
        mpv_set_wakeup_callback(mpv, { context in
            guard let context else { return }
            Unmanaged<MPVCore>.fromOpaque(context).takeUnretainedValue().drain()
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    var isReady: Bool { handle != nil }

    /// Must be called before the last reference goes away.
    func shutdown(then finished: (@Sendable () -> Void)? = nil) {
        guard let handle else { finished?(); return }
        mpv_set_wakeup_callback(handle, nil, nil)
        // Retaining self until the queue is empty keeps in-flight event reads safe.
        queue.async { [self] in
            defer { finished?() }
            guard let mpv = self.handle else { return }
            self.handle = nil
            mpv_terminate_destroy(mpv)
        }
    }

    // MARK: Commands

    func command(_ arguments: String...) {
        guard let handle else { return }
        var pointers: [UnsafePointer<CChar>?] = arguments.map { UnsafePointer(strdup($0)) } + [nil]
        defer { pointers.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        let status = mpv_command_async(handle, 0, &pointers)
        if status < 0 { NSLog("mpv %@: %s", arguments.first ?? "", mpv_error_string(status)) }
    }

    func set(_ name: String, _ value: String) { command("set", name, value) }
    func set(_ name: String, _ value: Bool) { set(name, value ? "yes" : "no") }
    func set(_ name: String, _ value: Double) { set(name, String(value)) }

    func string(_ name: String) -> String? {
        guard let handle, let raw = mpv_get_property_string(handle, name) else { return nil }
        defer { mpv_free(raw) }
        return String(cString: raw)
    }

    func load(_ url: URL, start: Double, paused: Bool = false) {
        set("pause", paused)
        command("loadfile", url.absoluteString, "replace", "-1", start > 0 ? "start=\(start)" : "")
    }

    /// Whether a video is configured, so there's a frame on screen.
    var hasDrawn: Bool { (string("osd-dimensions/w").flatMap(Int.init) ?? 0) > 0 }

    /// mpv's Metal output only reads the drawable's size when the video is reconfigured. Trimming
    /// a pixel off each side, and the next time putting it back, does that invisibly.
    func refreshOutputSize() {
        guard let w = string("video-dec-params/w").flatMap(Int.init), let h = string("video-dec-params/h").flatMap(Int.init), w > 64 else { return }
        isTrimmed.toggle()
        set("video-crop", isTrimmed ? "\(w - 2)x\(h - 1)+1+0" : "")
    }

    // MARK: Events

    private func drain() {
        queue.async { [weak self] in
            guard let self else { return }
            while let mpv = handle, let event = mpv_wait_event(mpv, 0)?.pointee, event.event_id != MPV_EVENT_NONE { handleEvent(event) }
        }
    }

    private func handleEvent(_ event: mpv_event) {
        switch event.event_id {
        case MPV_EVENT_FILE_LOADED: deliver(.loaded)
        case MPV_EVENT_END_FILE:
            guard let end = event.data?.assumingMemoryBound(to: mpv_event_end_file.self).pointee else { return }
            if end.reason == MPV_END_FILE_REASON_ERROR { deliver(.failed(String(cString: mpv_error_string(end.error)))) }
        case MPV_EVENT_LOG_MESSAGE:
            #if DEBUG
            if let log = event.data?.assumingMemoryBound(to: mpv_event_log_message.self).pointee {
                print("[mpv/\(String(cString: log.prefix))] \(String(cString: log.text))", terminator: "")
            }
            #endif
        case MPV_EVENT_PROPERTY_CHANGE:
            guard let property = event.data?.assumingMemoryBound(to: mpv_event_property.self).pointee else { return }
            let name = String(cString: property.name)
            if name == "track-list" {
                guard property.format == MPV_FORMAT_NODE, let node = property.data?.assumingMemoryBound(to: mpv_node.self).pointee,
                      node.format == MPV_FORMAT_NODE_ARRAY, let list = node.u.list?.pointee else { return }
                deliver(.tracks((0..<Int(list.num)).compactMap { MPVTrack(list.values[$0]) }))
                return
            }
            guard property.format != MPV_FORMAT_NONE, let data = property.data else { return }
            var number: Double { data.assumingMemoryBound(to: Double.self).pointee }
            var flag: Bool { data.assumingMemoryBound(to: CInt.self).pointee != 0 }
            switch name {
            case "time-pos": deliver(.time(number))
            case "duration": deliver(.duration(number))
            case "pause": deliver(.paused(flag))
            case "paused-for-cache", "seeking": deliver(.buffering(flag))
            case "eof-reached": if flag { deliver(.ended) }
            case "demuxer-cache-time": deliver(.cached(number))
            case "dwidth":
                if let w = string("dwidth").flatMap(Double.init), let h = string("dheight").flatMap(Double.init), w > 0, h > 0 { deliver(.size(CGSize(width: w, height: h))) }
            default: break
            }
        default: break
        }
    }
}

/// Hosts mpv's layer. While the window is changing size the current picture is simply scaled,
/// which is free; mpv only redraws at the new resolution once the size settles.
final class MPVHostView: NSView {
    private let core: MPVCore
    private var metal: MPVLayer { core.layer }
    private var settle: Task<Void, Never>?
    private var hasDrawn = false

    init(_ core: MPVCore) {
        self.core = core
        super.init(frame: .zero)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = .black
        layer?.addSublayer(core.layer)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        resize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        resize()
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        redraw()
    }

    private var pixelSize: CGSize {
        let scale = window?.backingScaleFactor ?? 2
        return CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
    }

    private func resize() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        if !hasDrawn { hasDrawn = core.hasDrawn }
        // Before the first frame there's nothing to scale, so size the drawable straight away.
        if !hasDrawn { metal.drawableSize = pixelSize }
        // Rounding leaves shapes that agree a hair apart; stretching hides it. Otherwise keep the shape.
        let drawn = metal.drawableSize
        metal.contentsGravity = abs(drawn.width / max(1, drawn.height) * bounds.height / bounds.width - 1) < 0.02 ? .resize : .resizeAspect
        metal.place(in: bounds, scale: window?.backingScaleFactor ?? 2)
        settle?.cancel()
        guard hasDrawn else { return }
        settle = Task {
            try? await Task.sleep(for: .milliseconds(120))
            if !Task.isCancelled, !inLiveResize { redraw() }
        }
    }

    private func redraw() {
        settle?.cancel()
        guard hasDrawn, pixelSize != metal.drawableSize else { return }
        metal.park(pixelSize)
        core.refreshOutputSize()
        settle = Task {
            // mpv waits for the current frame to finish before it reconfigures, and can miss its own
            // wake-up and stall for half a second. Any command wakes it.
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(15))
                if Task.isCancelled || !metal.hasParkedSize { return }
                core.command("ignore")
            }
            metal.applyParkedSize()
        }
    }

    // Clicks belong to the SwiftUI controls above.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// mpv verifies TLS against a file, not the keychain, so hand it the system's trusted roots.
/// Without this it would accept any certificate and could leak the Plex token.
nonisolated enum TrustStore {
    static let pemFile: String? = {
        var anchors: CFArray?
        guard SecTrustCopyAnchorCertificates(&anchors) == errSecSuccess, let certificates = anchors as? [SecCertificate] else { return nil }
        let pem = certificates.map { certificate in
            let body = (SecCertificateCopyData(certificate) as Data).base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
            return "-----BEGIN CERTIFICATE-----\n\(body)\n-----END CERTIFICATE-----\n"
        }.joined()
        let file = URL.cachesDirectory.appending(path: "roots.pem")
        guard (try? Data(pem.utf8).write(to: file, options: .atomic)) != nil else { return nil }
        return file.path(percentEncoded: false)
    }()
}
