import AppKit
import FoyerKit
import SwiftUI

struct PlayerWindow: View {
    @State private var player = PlayerModel.shared
    @State private var chrome = PlayerChrome.shared
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            Color.black
            if let core = player.core { VideoSurface(core: core).id(ObjectIdentifier(core)).allowsHitTesting(false) }
            if let error = player.error { PlayerError(message: error) }
            else if player.isBuffering { ProgressView().controlSize(.large).tint(.white).allowsHitTesting(false) }

            // Catches clicks between the controls.
            Color.clear.contentShape(.rect)
                .gesture(TapGesture(count: 2).exclusively(before: TapGesture()).onEnded { tap in
                    if chrome.panel != nil { chrome.dismissPanel(); return }
                    switch tap {
                    case .first: chrome.toggleFullScreen()
                    case .second: player.togglePause()
                    }
                    chrome.wake()
                })

            if chrome.visible { PlayerControls(chrome: chrome).transition(.opacity) }
            if chrome.panel == nil { PlayerPrompts(raised: chrome.visible) }
            if player.showsStats { StatsOverlay() }
        }
        .overlayPreferenceValue(PanelAnchor.self) { anchor in
            if let anchor, let panel = chrome.panel {
                GeometryReader { geo in
                    let rect = geo[anchor]
                    let width = min(310, geo.size.width - 32)
                    let right = max(16, min(geo.size.width - width - 16, geo.size.width - rect.maxX - 10))
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        PlayerPanel(panel: panel, chrome: chrome, width: width).id(panel)
                    }
                    .frame(width: width, height: max(100, rect.minY - 54))
                    .offset(x: geo.size.width - width - right, y: 14)
                }
                .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .animation(.easeOut(duration: 0.2), value: chrome.visible)
        .onContinuousHover { phase in if case .active = phase { chrome.wake() } }
        .onChange(of: player.videoSize, initial: true) { chrome.fit(player.videoSize) }
        .onChange(of: player.item?.displayTitle, initial: true) { chrome.window?.title = player.item?.displayTitle ?? "Player" }
        .focusable().focusEffectDisabled().focused($focused)
        .onKeyPress(phases: [.down, .repeat], action: handleKey)
        .onAppear { focused = true; chrome.wake() }
        .onChange(of: player.isPaused) { chrome.wake() }
        .onChange(of: player.item?.id) { chrome.dismissPanel() }
        .onChange(of: player.error) { if player.error != nil { chrome.dismissPanel() } }
        .onChange(of: chrome.panel) { if chrome.panel == nil { focused = true } }
        .onChange(of: chrome.visible, initial: true) { player.liftsSubtitles = chrome.visible }
        .onReceive(NotificationCenter.default.publisher(for: .closePlayerWindow)) { _ in chrome.close() }
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.intersection([.command, .control, .option]).isEmpty else { return .ignored }
        if chrome.panel != nil {
            if press.key == .escape { chrome.dismissPanel(); return .handled }
            if press.key == .return || press.key == .space || [.leftArrow, .rightArrow, .upArrow, .downArrow].contains(press.key) { return .ignored }
        }
        if press.phase == .repeat, [.return, .escape, .space].contains(press.key) || ["p", "f", "m", "k", "i"].contains(press.characters.lowercased()) { return .handled }
        switch press.key {
        case .space: player.togglePause()
        case .leftArrow: player.skip(press.modifiers.contains(.shift) ? -60 : -10)
        case .rightArrow: player.skip(press.modifiers.contains(.shift) ? 60 : 10)
        case .upArrow: player.nudgeVolume(5)
        case .downArrow: player.nudgeVolume(-5)
        case .return: if player.marker != nil { player.skipMarker() } else { chrome.toggleFullScreen() }
        case .escape: if chrome.isFullScreen { chrome.toggleFullScreen() } else { chrome.close() }
        default:
            switch press.characters.lowercased() {
            case "k": player.togglePause()
            case "j": player.skip(-10)
            case "l": player.skip(10)
            case "f": chrome.toggleFullScreen()
            case "p": chrome.togglePin()
            case "m": player.isMuted.toggle()
            case "c": player.cycleSubtitle()
            case "n": player.playNext()
            case "i": player.showsStats.toggle()
            case "[": player.stepSpeed(-1)
            case "]": player.stepSpeed(1)
            case ",": player.stepChapter(-1)
            case ".": player.stepChapter(1)
            default: return .ignored
            }
        }
        chrome.wake()
        return .handled
    }
}

private struct VideoSurface: NSViewRepresentable {
    let core: MPVCore
    func makeNSView(context: Context) -> MPVHostView { MPVHostView(core) }
    func updateNSView(_ view: MPVHostView, context: Context) {}
}

// MARK: - Window behaviour

/// Shows the controls and cursor on movement, hides them when the viewer settles.
@Observable
final class PlayerChrome: NSObject, NSWindowDelegate {
    static let shared = PlayerChrome()
    var visible = true
    private(set) var isFullScreen = false
    private(set) var transitioning = false
    private(set) var isPinned = false
    private(set) var panel: PlayerPanelKind?
    var pointerOverControls = false
    /// Open menus and drags keep the controls up.
    var holds = 0
    @ObservationIgnored private(set) var window: NSWindow?
    private enum Pending { case close, minimize }
    private var pending: Pending?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private var fittedSize: CGSize?

    func wake() {
        if !visible { visible = true; setTrafficLights(true) }
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled, holds == 0, panel == nil, !pointerOverControls, !transitioning,
                  !PlayerModel.shared.isPaused, PlayerModel.shared.error == nil else { return }
            visible = false
            setTrafficLights(false)
            if window?.isKeyWindow == true { NSCursor.setHiddenUntilMouseMoves(true) }
        }
    }

    private func setTrafficLights(_ on: Bool) {
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window?.standardWindowButton(button)?.animator().alphaValue = on ? 1 : 0
        }
    }

    func showPanel(_ kind: PlayerPanelKind) {
        panel = panel == kind ? nil : kind
        wake()
    }

    func dismissPanel() {
        panel = nil
        wake()
    }

    func togglePin() {
        guard let window, !isFullScreen, !transitioning else { return }
        isPinned.toggle()
        window.level = isPinned ? .floating : .normal
        window.orderFront(nil)
        wake()
    }

    func toggleFullScreen() {
        guard let window, !transitioning else { return }
        dismissPanel()
        transitioning = true
        window.level = .normal
        window.toggleFullScreen(nil)
    }

    private func fullScreenWillChange() {
        settleTask?.cancel()
        transitioning = true
        window?.level = .normal
        window?.resizeIncrements = CGSize(width: 1, height: 1)
        dismissPanel()
    }

    // Let AppKit finish restoring the frame before closing, minimizing or resizing.
    private func fullScreenDidChange() {
        guard let window else { return }
        isFullScreen = window.styleMask.contains(.fullScreen)
        // A cancelled animation can send both a failure and a completion notification.
        // Wait until the new frame settles and run the pending action only once.
        settleTask?.cancel()
        settleTask = Task { [weak window] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let window, self.window === window else { return }
            self.isFullScreen = window.styleMask.contains(.fullScreen)
            self.transitioning = false
            window.level = self.isPinned && !self.isFullScreen ? .floating : .normal
            if !self.isFullScreen { self.applyShape() }
            self.wake()
            if let action = self.pending { self.perform(action) }
        }
    }

    func close() { perform(.close) }
    func minimize() { perform(.minimize) }

    private func perform(_ action: Pending) {
        guard let window else { return }
        pending = action
        guard !transitioning else { return }
        if window.styleMask.contains(.fullScreen) { toggleFullScreen(); return }
        pending = nil
        switch action {
        case .close: window.close()
        case .minimize: window.performMiniaturize(nil)
        }
    }

    func present(app: AppModel) {
        pending = nil
        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            wake()
            return
        }
        let frame = NSRect(x: 0, y: 0, width: 1120, height: 630)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        self.window = window
        window.delegate = self
        window.identifier = .init("player")
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = .black
        window.collectionBehavior = [.fullScreenPrimary]
        window.tabbingMode = .disallowed
        window.level = isPinned ? .floating : .normal
        window.minSize = Self.minimumSize(for: nil)
        let view = NSHostingView(rootView: PlayerWindow().environment(app))
        view.sizingOptions = []
        window.contentView = view
        window.center()
        window.makeKeyAndOrderFront(nil)
        wake()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if transitioning || sender.styleMask.contains(.fullScreen) { close(); return false }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, window === closing else { return }
        hideTask?.cancel(); settleTask?.cancel()
        closing.delegate = nil
        window = nil; fittedSize = nil; panel = nil; pending = nil
        transitioning = false; isFullScreen = false; holds = 0; pointerOverControls = false
        PlayerModel.shared.stop()
    }

    func windowWillEnterFullScreen(_ notification: Notification) { fullScreenWillChange() }
    func windowWillExitFullScreen(_ notification: Notification) { fullScreenWillChange() }
    func windowDidEnterFullScreen(_ notification: Notification) { fullScreenDidChange() }
    func windowDidExitFullScreen(_ notification: Notification) { fullScreenDidChange() }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { fullScreenDidChange() }
    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        if window.styleMask.contains(.fullScreen) { pending = nil }
        fullScreenDidChange()
    }
    func windowDidResignKey(_ notification: Notification) { dismissPanel() }
    func windowDidDeminiaturize(_ notification: Notification) { wake() }

    /// The smallest window that still has room for the controls, in the video's own shape.
    static func minimumSize(for video: CGSize?) -> CGSize {
        let aspect = video.map { $0.width / $0.height } ?? 16 / 9
        let width = max(400, 200 * aspect)
        return CGSize(width: width.rounded(.up), height: (width / aspect).rounded(.up))
    }

    /// Gives the window the video's shape, so there are no black bars at any size.
    func fit(_ size: CGSize?) {
        guard window != nil, let size, size.width > 0, size.height > 0 else { return }
        // Ignore differences too small to see, such as a pixel trimmed off the edge.
        if let old = fittedSize, abs(old.width / old.height - size.width / size.height) < 0.004 { return }
        fittedSize = size
        applyShape()
    }

    func applyShape() {
        guard let window, let size = fittedSize, !transitioning, !isFullScreen else { return }
        let fit = PlayerModel.shared.fill == .fit
        if fit { window.aspectRatio = size } else { window.resizeIncrements = CGSize(width: 1, height: 1) }
        window.minSize = Self.minimumSize(for: size)
        if fit { reshape() }
    }

    /// Keeps the window's area and centre when the shape changes, within the screen.
    fileprivate func reshape() {
        guard let window, let size = fittedSize, !window.styleMask.contains(.fullScreen) else { return }
        let aspect = size.width / size.height, old = window.frame
        guard abs(old.width / old.height - aspect) > 0.004 else { return }
        let room = window.screen?.visibleFrame ?? old, smallest = Self.minimumSize(for: size)
        var width = max(smallest.width, (old.width * old.height * aspect).squareRoot())
        width = min(width, room.width, room.height * aspect).rounded()
        let height = (width / aspect).rounded()
        var frame = NSRect(x: old.midX - width / 2, y: old.midY - height / 2, width: width, height: height)
        frame.origin.x = max(room.minX, min(frame.minX, room.maxX - width))
        frame.origin.y = max(room.minY, min(frame.minY, room.maxY - height))
        window.setFrame(frame, display: true)
    }
}

// MARK: - Controls

struct PlayerControls: View {
    @Bindable var chrome: PlayerChrome
    @State private var player = PlayerModel.shared

    var body: some View {
        VStack(spacing: 0) {
            header.onHover { chrome.pointerOverControls = $0; chrome.wake() }
            Spacer()
            footer.onHover { chrome.pointerOverControls = $0; chrome.wake() }
        }
        .foregroundStyle(.white)
        .background {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom).frame(height: 130)
                Spacer(minLength: 0)
                LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom).frame(height: 220)
            }
            .allowsHitTesting(false)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(player.item?.displayTitle ?? "").font(.system(size: 14, weight: .semibold))
                if let item = player.item, item.kind == .episode { Text(item.displaySubtitle).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)) }
            }
            .lineLimit(1)
            Spacer()
            if player.source?.method == .transcode {
                Text("CONVERTING").font(.billing(12, .semibold)).foregroundStyle(.white.opacity(0.7))
                    .help("The server is converting this video. Choose Original quality to play the file untouched.")
            }
            iconButton("minus", "Minimize player") { chrome.minimize() }
            if !chrome.isFullScreen {
                iconButton(chrome.isPinned ? "pin.fill" : "pin", chrome.isPinned ? "Unpin player" : "Pin player on top", selected: chrome.isPinned) { chrome.togglePin() }
                    .disabled(chrome.transitioning)
            }
        }
        .padding(.leading, chrome.isFullScreen ? 24 : 84).padding(.trailing, 16).padding(.top, chrome.isFullScreen ? 18 : 8)
        .frame(minHeight: 44)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Scrubber(chrome: chrome)
            // Small windows keep the essentials; the rest still have keys.
            ViewThatFits(in: .horizontal) { buttons(compact: false); buttons(compact: true) }
        }
        .padding(.horizontal, 20).padding(.bottom, 16)
    }

    private func buttons(compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 14) {
            iconButton(player.isPaused ? "play.fill" : "pause.fill", player.isPaused ? "Play" : "Pause", size: 22) { player.togglePause() }
            if !compact {
                iconButton("gobackward.10", "Back 10 seconds", size: 18) { player.skip(-10) }
                iconButton("goforward.10", "Forward 10 seconds", size: 18) { player.skip(10) }
            }
            iconButton(player.isMuted || player.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", player.isMuted ? "Unmute" : "Mute") { player.isMuted.toggle() }
            if !compact { Slider(value: $player.volume, in: 0...100).controlSize(.mini).frame(width: 86).tint(.white).accessibilityLabel("Volume") }
            Text("\(Self.clock(player.position)) / \(Self.clock(player.duration))").font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.8)).lineLimit(1).fixedSize()
            Spacer(minLength: 0)
            if !compact && player.speed != 1 { Text("\(player.speed.formatted())×").font(.system(size: 12, weight: .semibold)) }
            if !compact && player.next != nil { iconButton("forward.end.fill", "Next") { player.playNext() } }
            if player.chapters.count > 1 && !compact { panelButton(.chapters) }
            panelButton(.subtitles)
            if !compact { panelButton(.audio) }
            panelButton(.options)
            iconButton(chrome.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", chrome.isFullScreen ? "Leave full screen" : "Full screen") { chrome.toggleFullScreen() }
                .disabled(chrome.transitioning)
        }
    }

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    private func iconButton(_ symbol: String, _ label: String, size: CGFloat = 16, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button { chrome.dismissPanel(); action() } label: {
            Image(systemName: symbol).font(.system(size: size, weight: .medium)).frame(width: 30, height: 30).contentShape(.rect)
        }
        .buttonStyle(PlayerIconStyle(selected: selected)).help(label).accessibilityLabel(label)
    }

    private func panelButton(_ kind: PlayerPanelKind) -> some View {
        let selected = chrome.panel == kind
        let symbol = kind == .subtitles && player.subtitleID != nil ? "captions.bubble.fill" : kind.icon
        return Button { chrome.showPanel(kind) } label: {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                .frame(width: 30, height: 30).contentShape(.rect)
        }
        .buttonStyle(PlayerIconStyle(selected: selected))
        .help(kind.rawValue).accessibilityLabel(kind.rawValue)
        .accessibilityValue(selected ? "Expanded" : "Collapsed")
        .anchorPreference(key: PanelAnchor.self, value: .bounds) { selected ? $0 : nil }
    }
}

private struct Scrubber: View {
    let chrome: PlayerChrome
    @State private var player = PlayerModel.shared
    @State private var hover: CGFloat?
    @State private var drag: Double?
    @State private var thumbnail: CGImage?

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let shown = drag ?? player.position
            let active = hover != nil || drag != nil
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22))
                Capsule().fill(.white.opacity(0.25)).frame(width: x(player.cachedUntil, width))
                Capsule().fill(.white).frame(width: x(shown, width))
                ForEach(player.chapters.dropFirst()) { chapter in
                    Rectangle().fill(.black.opacity(0.55)).frame(width: 2).offset(x: x(Double(chapter.start) / 1000, width))
                }
            }
            .frame(height: active ? 7 : 4).clipShape(.capsule)
            .overlay(alignment: .leading) { Circle().fill(.white).frame(width: 14, height: 14).offset(x: x(shown, width) - 7).opacity(active ? 1 : 0) }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .overlay(alignment: .topLeading) { preview(width) }
            .onContinuousHover { phase in
                if case .active(let point) = phase { hover = point.x } else { hover = nil }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if drag == nil { chrome.dismissPanel(); chrome.holds += 1 }
                    hover = value.location.x
                    drag = time(value.location.x, width)
                }
                .onEnded { value in
                    player.seek(to: time(value.location.x, width))
                    drag = nil
                    chrome.holds -= 1
                    chrome.wake()
                })
            .animation(.easeOut(duration: 0.12), value: active)
        }
        .frame(height: 18)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue(PlayerControls.clock(player.position))
        .accessibilityAdjustableAction { player.skip($0 == .increment ? 10 : -10) }
    }

    private func x(_ seconds: Double, _ width: CGFloat) -> CGFloat {
        guard player.duration > 0 else { return 0 }
        return width * max(0, min(1, seconds / player.duration))
    }

    private func time(_ x: CGFloat, _ width: CGFloat) -> Double { max(0, min(1, x / max(1, width))) * player.duration }

    @ViewBuilder private func preview(_ width: CGFloat) -> some View {
        if let hover {
            let seconds = time(hover, width)
            let hasImage = player.part?.hasScrubThumbnails == true
            let boxWidth: CGFloat = hasImage ? 200 : 120
            VStack(spacing: 6) {
                if hasImage {
                    ZStack {
                        Color.black
                        if let thumbnail { Image(decorative: thumbnail, scale: 1).resizable().aspectRatio(contentMode: .fill) }
                    }
                    .frame(width: boxWidth, height: 112).clipShape(.rect(cornerRadius: 8))
                }
                Text(label(seconds)).font(.system(size: 12, weight: .semibold).monospacedDigit()).lineLimit(1).shadow(radius: 3)
            }
            .frame(width: boxWidth)
            .offset(x: max(0, min(width - boxWidth, hover - boxWidth / 2)), y: hasImage ? -142 : -24)
            .allowsHitTesting(false)
            .task(id: Int(seconds / 5)) {
                guard let part = player.part, let url = player.server?.personal?.scrubThumbnailURL(part: part, at: Int(seconds * 1000)) else { return }
                if let image = await ImageStore.shared.image(url), !Task.isCancelled { thumbnail = image }
            }
        }
    }

    private func label(_ seconds: Double) -> String {
        let chapter = player.chapters.last { Double($0.start) / 1000 <= seconds }?.title
        return [PlayerControls.clock(seconds), chapter].compactMap { $0 }.joined(separator: "  ")
    }
}

// MARK: - Overlays

/// Skip buttons and the up-next card. They show even while the controls are hidden.
private struct PlayerPrompts: View {
    let raised: Bool
    @State private var player = PlayerModel.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .trailing) {
            Spacer()
            if let next = player.next, let left = player.upNextCountdown {
                HStack(spacing: 14) {
                    Artwork(path: next.still, width: 160, height: 90).frame(width: 160, height: 90).clipShape(.rect(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Next in \(left)").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).monospacedDigit()
                        Text(next.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Text(next.episodeCode ?? next.displaySubtitle).font(.billing(13)).foregroundStyle(.white.opacity(0.7))
                        HStack {
                            Button("Play now") { player.playNext() }.buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                            Button("Keep watching") { player.cancelUpNext() }.buttonStyle(.bordered)
                        }
                        .controlSize(.small).padding(.top, 2)
                    }
                    .frame(width: 210, alignment: .leading)
                }
                .padding(12).glassEffect(.regular, in: .rect(cornerRadius: 16))
                .transition(.move(edge: .trailing).combined(with: .opacity))
            } else if let marker = player.marker, marker.kind == .intro {
                let fraction = (player.position * 1000 - Double(marker.start)) / Double(marker.end - marker.start)
                Button { player.skipMarker() } label: {
                    HStack(spacing: 10) {
                        ZStack {
                            Circle().stroke(Color.house.opacity(0.16), lineWidth: 2)
                            Circle().trim(from: 0, to: min(1, max(0, fraction)))
                                .stroke(Color.house, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Image(systemName: "forward.end.fill").font(.system(size: 11, weight: .bold))
                        }
                        .frame(width: 24, height: 24).accessibilityHidden(true)
                        Text("Skip Intro").font(.system(size: 15, weight: .semibold))
                    }
                    .padding(.leading, 14).padding(.trailing, 21).frame(height: 48)
                    .contentShape(.capsule)
                }
                .buttonStyle(SkipIntroStyle())
                .help("Skip to \(PlayerControls.clock(Double(marker.end) / 1000)) (Return)")
                .accessibilityHint("Jump to \(PlayerControls.clock(Double(marker.end) / 1000))")
                .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            } else if let marker = player.marker {
                Button { player.skipMarker() } label: {
                    Text(marker.kind == .commercial ? "Skip ad" : "Skip credits")
                        .font(.system(size: 14, weight: .semibold)).padding(.horizontal, 20).frame(height: 40).contentShape(.capsule)
                }
                .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule).help("Return")
                .transition(.opacity)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, 24).padding(.bottom, raised ? 104 : 32)
        .animation(.snappy, value: player.upNextCountdown == nil)
        .animation(.easeOut(duration: 0.2), value: player.marker)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: raised)
    }
}

private struct SkipIntroStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.house)
            .background(hovering ? Color.white : Color.ivory, in: .capsule)
            .overlay(Capsule().strokeBorder(Color.black.opacity(0.13), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
            .scaleEffect(reduceMotion ? 1 : configuration.isPressed ? 0.96 : hovering ? 1.035 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.16), value: hovering)
            .onHover { hovering = $0 }
    }
}

private struct StatsOverlay: View {
    @State private var player = PlayerModel.shared
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 4) {
                ForEach(PlaybackStats(player).rows, id: \.0) { row in
                    GridRow { Text(row.0).foregroundStyle(.white.opacity(0.6)); Text(row.1) }
                }
            }
            .font(.system(size: 12).monospacedDigit()).foregroundStyle(.white)
            .padding(14).background(.black.opacity(0.7), in: .rect(cornerRadius: 10))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 60).padding(.leading, 20).allowsHitTesting(false)
    }
}

private struct PlayerError: View {
    let message: String
    var body: some View {
        VStack(spacing: 14) {
            Text("Playback stopped").font(.billing(34, .bold))
            Text(message).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center).frame(maxWidth: 440)
            HStack {
                Button("Try again") { PlayerModel.shared.retry() }.buttonStyle(.primaryAction)
                if PlayerModel.shared.server?.personal != nil, PlayerModel.shared.quality == .original {
                    Button("Convert on the server") { PlayerModel.shared.selectQuality(.p1080High) }.buttonStyle(.quiet)
                }
            }
        }
        .foregroundStyle(.white).padding(30).zIndex(1)
    }
}
