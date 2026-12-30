import Libmpv
import QuartzCore
import SwiftUI
import UIKit

/// One direct-play session. libmpv owns the decoder and the Metal swapchain;
/// SwiftUI may move the surface between hosts without restarting the stream.
@MainActor @Observable
final class LocalVideo {
    struct Track: Sendable, Identifiable {
        let id: Int
        let kind: String
        let label: String
        let selected: Bool
        let codec: String?
    }

    enum Event: Sendable {
        case loaded, ended, failed, buffering(Bool), paused(Bool)
        case position(Double), duration(Double), tracks([Track])
    }

    private struct Request {
        let url: URL
        var start: Double
        var paused: Bool
        let hdr: Bool
    }

    private let onEvent: @MainActor (Event) -> Void
    private(set) var info = "Opening original file"
    @ObservationIgnored private weak var host: VideoHost?
    @ObservationIgnored private var decoder: LocalDecoder?
    @ObservationIgnored private var request: Request?
    @ObservationIgnored private var aspect: CGFloat = 16 / 9
    @ObservationIgnored private var zoom = false
    @ObservationIgnored private var rate = 1.0

    init(onEvent: @escaping @MainActor (Event) -> Void) {
        self.onEvent = onEvent
    }

    deinit { decoder?.close() }

    func load(url: URL, start: Double, paused: Bool, hdr: Bool) {
        stop()
        guard Self.canOpen(url) else { onEvent(.failed); return }
        request = Request(url: url, start: start.isFinite ? max(0, start) : 0, paused: paused, hdr: hdr)
        info = "Opening original file"
        if let host { mount(in: host) }
    }

    private static func canOpen(_ url: URL) -> Bool {
        url.isFileURL || (["https", "http"].contains(url.scheme?.lowercased()) && url.host != nil && url.user == nil && url.password == nil)
    }

    fileprivate func mount(in host: VideoHost) {
        self.host = host
        guard let screen = host.window?.windowScene?.screen, host.bounds.width > 1, host.bounds.height > 1 else { return }
        if let decoder {
            position(decoder.layer, in: host)
            return
        }
        guard let request else { return }
        guard let roots = VideoTrust.pemFile else {
            self.request = nil
            onEvent(.failed)
            return
        }

        // Keep a constant landscape drawable for the lifetime of the stream.
        // Replacing the drawable on rotation can race MoltenVK's next present.
        let layer = PhoneVideoLayer()
        let pixels = screen.nativeBounds.size
        let width = max(pixels.width, pixels.height)
        let height = (width * 9 / 16 / 2).rounded() * 2
        layer.framebufferOnly = true
        layer.backgroundColor = UIColor.black.cgColor
        layer.contentsScale = screen.nativeScale
        layer.bounds = CGRect(x: 0, y: 0, width: width / screen.nativeScale, height: height / screen.nativeScale)
        layer.drawableSize = CGSize(width: width, height: height)
        position(layer, in: host)

        let decoder = LocalDecoder(layer: layer) { [weak self] sender, event in
            guard let self, self.decoder === sender else { return }
            switch event {
            case .playback(let update): self.onEvent(update)
            case .video(let aspect, let description):
                self.aspect = aspect
                self.info = description
                if let host = self.host { self.position(sender.layer, in: host) }
            }
        }
        self.decoder = decoder
        decoder.open(request.url, start: request.start, paused: request.paused, speed: rate,
                     hdr: request.hdr && screen.potentialEDRHeadroom > 1, roots: roots)
    }

    private func position(_ layer: PhoneVideoLayer, in host: VideoHost) {
        let canvas = layer.bounds.size
        guard canvas.width > 0, canvas.height > 0, aspect > 0 else { return }
        // mpv letterboxes into the canvas. Fit the active picture, ignoring its
        // black bars, then let the host clip the excess when zoom is enabled.
        let width = min(canvas.width, canvas.height * aspect)
        let x = host.bounds.width / width, y = host.bounds.height / (width / aspect)
        let scale = zoom ? max(x, y) : min(x, y)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if layer.superlayer !== host.layer { host.layer.addSublayer(layer) }
        layer.position = CGPoint(x: host.bounds.midX, y: host.bounds.midY)
        layer.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        CATransaction.commit()
    }

    func fill(_ enabled: Bool) {
        zoom = enabled
        if let host, let decoder { position(decoder.layer, in: host) }
    }

    func pause(_ paused: Bool) {
        request?.paused = paused
        decoder?.command(["set", "pause", paused ? "yes" : "no"])
    }

    func seek(_ seconds: Double) {
        guard seconds.isFinite else { return }
        let time = max(0, seconds)
        request?.start = time
        decoder?.command(["seek", String(time), "absolute+exact"])
    }

    func speed(_ rate: Double) {
        guard rate.isFinite, rate > 0 else { return }
        self.rate = rate
        decoder?.command(["set", "speed", String(rate)])
    }

    func select(_ kind: String, id: Int?) {
        guard let key = ["audio": "aid", "sub": "sid", "video": "vid"][kind] else { return }
        decoder?.command(["set", key, id.map(String.init) ?? "no"])
    }

    func addSubtitle(_ url: URL, title: String, select: Bool) {
        guard Self.canOpen(url) else { return }
        decoder?.command(["sub-add", url.absoluteString, select ? "select" : "auto", title])
    }

    func stop() {
        request = nil
        aspect = 16 / 9
        guard let old = decoder else { return }
        decoder = nil
        old.layer.removeFromSuperlayer()
        old.close()
    }
}

struct LocalVideoSurface: UIViewRepresentable {
    let engine: LocalVideo

    func makeUIView(context: Context) -> UIView { VideoHost(engine) }

    func updateUIView(_ uiView: UIView, context: Context) {
        guard let host = uiView as? VideoHost, host.engine !== engine else { return }
        host.engine = engine
        host.setNeedsLayout()
    }
}

@MainActor private final class VideoHost: UIView {
    weak var engine: LocalVideo?

    init(_ engine: LocalVideo) {
        self.engine = engine
        super.init(frame: .zero)
        clipsToBounds = true
        backgroundColor = .black
        isUserInteractionEnabled = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        engine?.mount(in: self)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { engine?.mount(in: self) }
    }
}

private final class PhoneVideoLayer: CAMetalLayer, @unchecked Sendable {
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            // Ignore transient 1x1 surfaces used by MoltenVK during reconfiguration.
            if newValue.width > 1 && newValue.height > 1 { super.drawableSize = newValue }
        }
    }

    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread { applyEDR(newValue); return }
            // SDK isolates CAMetalLayer property setters independently of the Sendable layer.
            nonisolated(unsafe) let target = self
            DispatchQueue.main.async { target.applyEDR(newValue) }
        }
    }

    private func applyEDR(_ enabled: Bool) { super.wantsExtendedDynamicRangeContent = enabled }
}

/// The handle is touched only on this serial queue, including startup, commands,
/// event copying and teardown. The layer outlives mpv's final render callback.
private final class LocalDecoder: @unchecked Sendable {
    enum Update: Sendable {
        case playback(LocalVideo.Event)
        case video(CGFloat, String)
    }

    let layer: PhoneVideoLayer
    private let deliver: @MainActor @Sendable (LocalDecoder, Update) -> Void
    private let queue = DispatchQueue(label: "app.foyer.local-video", qos: .userInitiated)
    private var handle: OpaquePointer?
    private var lastTime: UInt64 = 0
    private var buffering = false
    private var seeking = false
    private var hasLoaded = false
    private var didEnd = false

    init(layer: PhoneVideoLayer, deliver: @escaping @MainActor @Sendable (LocalDecoder, Update) -> Void) {
        self.layer = layer
        self.deliver = deliver
    }

    private func send(_ update: Update) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.deliver(self, update)
        }
    }

    func open(_ url: URL, start: Double, paused: Bool, speed: Double, hdr: Bool, roots: String) {
        queue.async { [self] in
            guard let mpv = mpv_create() else { send(.playback(.failed)); return }
            var wid = Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
            let options = [
                "vo": "gpu-next", "gpu-api": "vulkan", "gpu-context": "moltenvk", "hwdec": "videotoolbox",
                "tls-verify": "yes", "tls-ca-file": roots, "msg-level": "all=no", "terminal": "no",
                "target-colorspace-hint": hdr ? "yes" : "no",
                "audio-channels": "auto-safe", "sub-auto": "no", "audio-file-auto": "no",
                "keep-open": "yes", "idle": "yes", "osc": "no", "osd-level": "0",
                "config": "no", "ytdl": "no", "load-scripts": "no", "load-auto-profiles": "no",
                "input-default-bindings": "no", "input-vo-keyboard": "no", "input-media-keys": "no",
                "cache": "yes", "demuxer-max-bytes": "64MiB", "demuxer-max-back-bytes": "24MiB",
                "network-timeout": "25", "pause": paused ? "yes" : "no", "speed": String(speed)
            ]
            guard mpv_set_option(mpv, "wid", MPV_FORMAT_INT64, &wid) >= 0 else {
                mpv_destroy(mpv); send(.playback(.failed)); return
            }
            for (key, value) in options {
                let status = mpv_set_option_string(mpv, key, value)
                if status < 0 && ["tls-verify", "tls-ca-file", "vo", "gpu-api", "gpu-context", "msg-level"].contains(key) {
                    mpv_destroy(mpv); send(.playback(.failed)); return
                }
            }
            if hdr { mpv_set_option_string(mpv, "hdr-compute-peak", "no") }
            guard mpv_initialize(mpv) >= 0 else { mpv_destroy(mpv); send(.playback(.failed)); return }
            handle = mpv
            for (key, format) in [("time-pos", MPV_FORMAT_DOUBLE), ("duration", MPV_FORMAT_DOUBLE),
                                  ("pause", MPV_FORMAT_FLAG), ("paused-for-cache", MPV_FORMAT_FLAG),
                                  ("seeking", MPV_FORMAT_FLAG), ("eof-reached", MPV_FORMAT_FLAG),
                                  ("track-list", MPV_FORMAT_NODE)] {
                mpv_observe_property(mpv, 0, key, format)
            }
            mpv_set_wakeup_callback(mpv, { context in
                guard let context else { return }
                Unmanaged<LocalDecoder>.fromOpaque(context).takeUnretainedValue().wake()
            }, Unmanaged.passUnretained(self).toOpaque())
            execute(["loadfile", url.absoluteString, "replace", "-1", start > 0 ? "start=\(start)" : ""], tag: 1)
        }
    }

    func command(_ parts: [String]) {
        queue.async { [self] in execute(parts) }
    }

    private func execute(_ parts: [String], tag: UInt64 = 0) {
        guard let handle else { return }
        var args: [UnsafePointer<CChar>?] = parts.map { UnsafePointer(strdup($0)) } + [nil]
        defer { for pointer in args { free(UnsafeMutablePointer(mutating: pointer)) } }
        if mpv_command_async(handle, tag, &args) < 0 && tag == 1 { send(.playback(.failed)) }
    }

    func close() {
        queue.async { [self] in
            guard let mpv = handle else { return }
            mpv_set_wakeup_callback(mpv, nil, nil)
            handle = nil
            mpv_terminate_destroy(mpv)
        }
    }

    private func wake() {
        queue.async { [weak self] in
            guard let self, let mpv = self.handle else { return }
            while let event = mpv_wait_event(mpv, 0)?.pointee, event.event_id != MPV_EVENT_NONE { read(event) }
        }
    }

    private func property(_ key: String) -> String? {
        guard let handle, let data = mpv_get_property_string(handle, key) else { return nil }
        defer { mpv_free(data) }
        return String(cString: data)
    }

    private func videoInfo() {
        guard let w = property("dwidth").flatMap(Double.init), let h = property("dheight").flatMap(Double.init),
              w.isFinite, h.isFinite, w > 0, h > 0 else { return }
        let hw = property("hwdec-current")
        let decoder = hw == "videotoolbox" ? "VideoToolbox" : (hw == nil || hw == "no" ? "Software" : hw!)
        let transfer = property("video-params/gamma")
        let signal = transfer == "pq" ? "PQ source" : transfer == "hlg" ? "HLG source" : nil
        let output = layer.wantsExtendedDynamicRangeContent ? "Metal EDR" : "Metal"
        send(.video(w / h, [decoder, signal, output].compactMap { $0 }.joined(separator: " · ")))
    }

    private func read(_ event: mpv_event) {
        switch event.event_id {
        case MPV_EVENT_FILE_LOADED:
            hasLoaded = true
            send(.playback(.loaded))
        case MPV_EVENT_VIDEO_RECONFIG, MPV_EVENT_PLAYBACK_RESTART:
            videoInfo()
        case MPV_EVENT_COMMAND_REPLY:
            if event.reply_userdata == 1 && event.error < 0 { send(.playback(.failed)) }
        case MPV_EVENT_END_FILE:
            guard let end = event.data?.assumingMemoryBound(to: mpv_event_end_file.self).pointee else { return }
            if end.reason == MPV_END_FILE_REASON_ERROR { send(.playback(.failed)) }
            if end.reason == MPV_END_FILE_REASON_EOF && !didEnd { didEnd = true; send(.playback(.ended)) }
        case MPV_EVENT_PROPERTY_CHANGE:
            guard let p = event.data?.assumingMemoryBound(to: mpv_event_property.self).pointee,
                  let data = p.data else { return }
            switch (String(cString: p.name), p.format) {
            case ("time-pos", MPV_FORMAT_DOUBLE):
                let position = data.load(as: Double.self)
                let clock = DispatchTime.now().uptimeNanoseconds
                if position.isFinite, position >= 0, clock - lastTime >= 250_000_000 {
                    lastTime = clock
                    send(.playback(.position(position)))
                }
            case ("duration", MPV_FORMAT_DOUBLE):
                let value = data.load(as: Double.self)
                if value.isFinite && value > 0 { send(.playback(.duration(value))) }
            case ("pause", MPV_FORMAT_FLAG): send(.playback(.paused(data.load(as: CInt.self) != 0)))
            case ("paused-for-cache", MPV_FORMAT_FLAG), ("seeking", MPV_FORMAT_FLAG):
                if String(cString: p.name) == "seeking" { seeking = data.load(as: CInt.self) != 0 }
                else { buffering = data.load(as: CInt.self) != 0 }
                send(.playback(.buffering(buffering || seeking)))
            case ("eof-reached", MPV_FORMAT_FLAG):
                let end = data.load(as: CInt.self) != 0
                if end && hasLoaded && !didEnd { send(.playback(.ended)) }
                didEnd = end
            case ("track-list", MPV_FORMAT_NODE):
                let node = data.load(as: mpv_node.self)
                guard node.format == MPV_FORMAT_NODE_ARRAY, let list = node.u.list?.pointee else { return }
                let tracks = (0..<Int(list.num)).compactMap { Self.track(list.values[$0]) }
                send(.playback(.tracks(tracks)))
            default: break
            }
        default: break
        }
    }

    private static func track(_ node: mpv_node) -> LocalVideo.Track? {
        guard node.format == MPV_FORMAT_NODE_MAP, let list = node.u.list?.pointee else { return nil }
        var values: [String: mpv_node] = [:]
        for i in 0..<Int(list.num) {
            if let k = list.keys[i] { values[String(cString: k)] = list.values[i] }
        }
        func string(_ key: String) -> String? {
            guard let entry = values[key], entry.format == MPV_FORMAT_STRING, let p = entry.u.string else { return nil }
            return String(cString: p)
        }
        guard let key = values["id"], key.format == MPV_FORMAT_INT64, let id = Int(exactly: key.u.int64),
              let type = string("type"), ["video", "sub", "audio"].contains(type) else { return nil }
        let title = string("title").flatMap { $0.contains("://") || $0.contains("Token=") ? nil : $0 }
        let codec = string("codec"), selected = values["selected"]
        let label = [string("lang"), title, codec?.uppercased()].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return .init(id: id, kind: type, label: label.isEmpty ? "Track \(id)" : label,
                     selected: selected?.format == MPV_FORMAT_FLAG && selected?.u.flag != 0, codec: codec)
    }
}
