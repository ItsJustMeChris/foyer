import AppKit
import FoyerKit
import SwiftUI

struct PlayerWindow: View {
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var player = PlayerModel.shared
    @State private var chrome = PlayerChrome()
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            Color.black
            if let core = player.core { VideoSurface(core: core).id(ObjectIdentifier(core)) }
            if let error = player.error { PlayerError(message: error) }
            else if player.isBuffering { ProgressView().controlSize(.large).tint(.white).allowsHitTesting(false) }

            // Catches clicks between the controls.
            Color.clear.contentShape(.rect)
                .onTapGesture(count: 2) { chrome.toggleFullScreen() }
                .simultaneousGesture(TapGesture().onEnded { player.togglePause(); chrome.wake() })

            if chrome.visible { PlayerControls(chrome: chrome).transition(.opacity) }
            PlayerPrompts(raised: chrome.visible)
            if player.showsStats { StatsOverlay() }
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .animation(.easeOut(duration: 0.2), value: chrome.visible)
        .onContinuousHover { phase in if case .active = phase { chrome.wake() } }
        .background(PlayerWindowAccessor(chrome: chrome, videoSize: player.videoSize))
        .focusable().focusEffectDisabled().focused($focused)
        .onKeyPress(phases: [.down, .repeat], action: handleKey)
        .onAppear { focused = true; chrome.wake() }
        .onChange(of: player.isPaused) { chrome.wake() }
        .onChange(of: chrome.visible, initial: true) { player.liftsSubtitles = chrome.visible }
        .onDisappear { player.stop(); chrome.detach() }
        .onReceive(NotificationCenter.default.publisher(for: .closePlayerWindow)) { _ in dismissWindow(id: "player") }
        .navigationTitle(player.item?.displayTitle ?? "Player")
        .frame(minWidth: smallest.width, minHeight: smallest.height - chrome.titleBarHeight)
    }

    private var smallest: CGSize { PlayerChrome.minimumSize(for: player.videoSize) }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.intersection([.command, .control, .option]).isEmpty else { return .ignored }
        switch press.key {
        case .space: player.togglePause()
        case .leftArrow: player.skip(press.modifiers.contains(.shift) ? -60 : -10)
        case .rightArrow: player.skip(press.modifiers.contains(.shift) ? 60 : 10)
        case .upArrow: player.nudgeVolume(5)
        case .downArrow: player.nudgeVolume(-5)
        case .return: if player.marker != nil { player.skipMarker() } else { chrome.toggleFullScreen() }
        case .escape: if chrome.isFullScreen { chrome.toggleFullScreen() } else { dismissWindow(id: "player") }
        default:
            switch press.characters.lowercased() {
            case "k": player.togglePause()
            case "j": player.skip(-10)
            case "l": player.skip(10)
            case "f": chrome.toggleFullScreen()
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
final class PlayerChrome {
    var visible = true
    var isFullScreen = false
    /// SwiftUI adds this to the content's minimum height even though the video runs underneath it.
    var titleBarHeight: CGFloat = 32
    var isPinned = false { didSet { window?.level = isPinned ? .floating : .normal } }
    /// Open menus and drags keep the controls up.
    var holds = 0
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var fittedSize: CGSize?

    func wake() {
        if !visible { visible = true; setTrafficLights(true) }
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled, holds == 0, !PlayerModel.shared.isPaused, PlayerModel.shared.error == nil else { return }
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

    func toggleFullScreen() { window?.toggleFullScreen(nil) }

    func attach(_ window: NSWindow) {
        guard self.window !== window else { return }
        self.window = window
        window.isMovableByWindowBackground = true
        window.backgroundColor = .black
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.tabbingMode = .disallowed
        titleBarHeight = window.frame.height - window.contentLayoutRect.height
    }

    func detach() { hideTask?.cancel(); window = nil; fittedSize = nil }

    /// The smallest window that still has room for the controls, in the video's own shape.
    static func minimumSize(for video: CGSize?) -> CGSize {
        let aspect = video.map { $0.width / $0.height } ?? 16 / 9
        let width = max(400, 200 * aspect)
        return CGSize(width: width.rounded(.up), height: (width / aspect).rounded(.up))
    }

    /// Gives the window the video's shape, so there are no black bars at any size.
    func fit(_ size: CGSize?) {
        guard let window, let size, size.width > 0, size.height > 0 else { return }
        // Ignore differences too small to see, such as a pixel trimmed off the edge.
        if let old = fittedSize, abs(old.width / old.height - size.width / size.height) < 0.004 { return }
        fittedSize = size
        window.contentAspectRatio = size
        window.contentMinSize = Self.minimumSize(for: size)
        reshape()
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

private struct PlayerWindowAccessor: NSViewRepresentable {
    let chrome: PlayerChrome
    let videoSize: CGSize?

    final class Probe: NSView {
        var onWindow: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if let window { onWindow?(window) } }
    }

    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.onWindow = { [weak chrome] window in
            chrome?.attach(window)
            for (name, value) in [(NSWindow.didEnterFullScreenNotification, true), (NSWindow.didExitFullScreenNotification, false)] {
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak chrome] _ in
                    MainActor.assumeIsolated { chrome?.isFullScreen = value; if !value { chrome?.reshape() } }
                }
            }
        }
        return view
    }

    func updateNSView(_ view: Probe, context: Context) {
        let size = videoSize
        // Resizing the window inside a view update would re-enter layout.
        Task { chrome.fit(size) }
    }
}

// MARK: - Controls

private struct PlayerControls: View {
    @Bindable var chrome: PlayerChrome
    @State private var player = PlayerModel.shared

    var body: some View {
        VStack(spacing: 0) {
            header
            Spacer()
            footer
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
            iconButton(chrome.isPinned ? "pin.fill" : "pin", chrome.isPinned ? "Stop floating on top" : "Float on top") { chrome.isPinned.toggle() }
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
            if player.speed != 1 { Text("\(player.speed.formatted())×").font(.system(size: 12, weight: .semibold)) }
            if player.next != nil { iconButton("forward.end.fill", "Next") { player.playNext() } }
            if player.chapters.count > 1 { chapterMenu }
            subtitleMenu
            audioMenu
            optionsMenu
            iconButton(chrome.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", chrome.isFullScreen ? "Leave full screen" : "Full screen") { chrome.toggleFullScreen() }
        }
    }

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    private func iconButton(_ symbol: String, _ label: String, size: CGFloat = 16, action: @escaping () -> Void) -> some View {
        Button { action(); chrome.wake() } label: {
            Image(systemName: symbol).font(.system(size: size, weight: .medium)).frame(width: 30, height: 30).contentShape(.rect)
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private func menu<Content: View>(_ symbol: String, _ label: String, @ViewBuilder content: () -> Content) -> some View {
        Menu(content: content) { Image(systemName: symbol).font(.system(size: 16, weight: .medium)) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).frame(width: 30, height: 30).help(label).accessibilityLabel(label)
    }

    private func choice(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { on }, set: { _ in action() }))
    }

    private var chapterMenu: some View {
        menu("list.bullet", "Chapters") {
            ForEach(player.chapters) { chapter in
                Button("\(chapter.title ?? "Chapter \(chapter.index)")  –  \(Self.clock(Double(chapter.start) / 1000))") { player.seek(to: Double(chapter.start) / 1000) }
            }
        }
    }

    private var subtitleMenu: some View {
        menu(player.subtitleID == nil ? "captions.bubble" : "captions.bubble.fill", "Subtitles") {
            choice("Off", player.subtitleID == nil) { player.selectSubtitle(nil) }
            ForEach(player.subtitleStreams) { stream in choice(stream.label, stream.id == player.subtitleID) { player.selectSubtitle(stream) } }
            Divider()
            Menu("Timing (\(Self.offset(player.subtitleDelay)))") {
                Button("Show 0.1 s later") { player.subtitleDelay += 0.1 }
                Button("Show 0.1 s earlier") { player.subtitleDelay -= 0.1 }
                Button("Reset") { player.subtitleDelay = 0 }
            }
        }
    }

    private var audioMenu: some View {
        menu("waveform", "Audio") {
            ForEach(player.audioStreams) { stream in choice(stream.label, stream.id == player.audioID) { player.selectAudio(stream) } }
            Divider()
            Menu("Sync (\(Self.offset(player.audioDelay)))") {
                Button("Play 50 ms later") { player.audioDelay += 0.05 }
                Button("Play 50 ms earlier") { player.audioDelay -= 0.05 }
                Button("Reset") { player.audioDelay = 0 }
            }
        }
    }

    private var optionsMenu: some View {
        menu("slider.horizontal.3", "Playback options") {
            if player.server?.personal != nil { Menu("Quality") { ForEach(PlaybackQuality.allCases) { q in choice(q.label, q == player.quality) { player.selectQuality(q) } } } }
            if player.copies.count > 1 {
                Menu("Version") { ForEach(player.copies) { copy in choice([copy.name, copy.detail].joined(separator: "  –  "), copy.id == player.copy?.id) { player.selectCopy(copy) } } }
            }
            Menu("Speed") { ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { s in choice("\(s.formatted())×", s == player.speed) { player.speed = s } } }
            Menu("Picture") { ForEach(PlayerModel.Fill.allCases, id: \.self) { f in choice(f.rawValue, f == player.fill) { player.fill = f } } }
            Divider()
            choice("Playback details", player.showsStats) { player.showsStats.toggle() }
        }
    }

    private static func offset(_ seconds: Double) -> String { abs(seconds) < 0.001 ? "in sync" : String(format: "%+.2f s", seconds) }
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
                    if drag == nil { chrome.holds += 1 }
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
            } else if let marker = player.marker {
                Button { player.skipMarker() } label: {
                    Text(marker.kind == .intro ? "Skip intro" : marker.kind == .commercial ? "Skip ad" : "Skip credits")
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
        .animation(.easeOut(duration: 0.2), value: raised)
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
                if PlayerModel.shared.quality == .original {
                    Button("Convert on the server") { PlayerModel.shared.selectQuality(.p1080High) }.buttonStyle(.quiet)
                }
            }
        }
        .foregroundStyle(.white).padding(30).zIndex(1)
    }
}
