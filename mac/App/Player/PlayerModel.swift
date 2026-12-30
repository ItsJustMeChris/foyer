import AppKit
import FoyerKit
import MediaPlayer
import Observation
import SwiftUI

@Observable
final class PlayerModel {
    static let shared = PlayerModel()

    // What's playing
    private(set) var item: MediaItem?
    private(set) var version = 0
    /// Every copy of what's playing, the preferred one first.
    private(set) var copies: [Copy] = []
    private(set) var source: PlaybackSource?
    private(set) var server: (any MediaProvider)?
    private(set) var next: MediaItem?
    private(set) var error: String?
    private(set) var videoSize: CGSize?

    // Where it is
    private(set) var position = 0.0
    private(set) var duration = 0.0
    private(set) var cachedUntil = 0.0
    private(set) var isPaused = false
    private(set) var isBuffering = true
    private(set) var hasStarted = false
    private(set) var upNextCountdown: Int?
    var useIntroDB = UserDefaults.standard.object(forKey: "useIntroDB") as? Bool ?? true {
        didSet {
            defaults.set(useIntroDB, forKey: "useIntroDB")
            refreshIntros()
        }
    }
    private var supplementalIntros: [Marker] = []
    @ObservationIgnored private var introTask: Task<Void, Never>?

    // How it sounds and looks
    var volume: Double { didSet { core?.set("volume", volume); defaults.set(volume, forKey: "volume") } }
    var isMuted = false { didSet { core?.set("mute", isMuted) } }
    var speed = 1.0 { didSet { core?.set("speed", speed) } }
    var audioDelay = 0.0 { didSet { core?.set("audio-delay", audioDelay) } }
    var subtitleDelay = 0.0 { didSet { core?.set("sub-delay", subtitleDelay) } }
    var fill = Fill.fit { didSet { applyFill(); PlayerChrome.shared.applyShape() } }
    var showsStats = false
    /// Moves subtitles above the controls while those are on screen.
    var liftsSubtitles = false { didSet { if liftsSubtitles != oldValue { core?.set("sub-pos", liftsSubtitles ? 84.0 : 100.0) } } }
    private(set) var quality: PlaybackQuality
    private(set) var audioID: Int?
    private(set) var subtitleID: Int?

    enum Fill: String, CaseIterable { case fit = "Fit", crop = "Fill screen", stretch = "Stretch" }

    private(set) var core: MPVCore?
    @ObservationIgnored private weak var app: AppModel?
    private var tracks: [MPVTrack] = []
    @ObservationIgnored private var queue: [MediaItem] = []
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    @ObservationIgnored private var countdown: Task<Void, Never>?
    @ObservationIgnored private var dismissedUpNext = false
    @ObservationIgnored private var pendingSeek: Double?
    @ObservationIgnored private var sleepBlock: NSObjectProtocol?
    private let defaults = UserDefaults.standard

    var isActive: Bool { item != nil }
    var part: MediaPart? { item?.versions.indices.contains(version) == true ? item?.versions[version].parts.first : nil }
    var audioStreams: [MediaStream] { streams(.audio) }
    var subtitleStreams: [MediaStream] { streams(.subtitle) }

    private func streams(_ kind: MediaStream.Kind) -> [MediaStream] {
        if let listed = part?.streams(kind), !listed.isEmpty { return listed }
        guard source?.method == .directPlay else { return [] }
        return tracks.filter { $0.type == (kind == .audio ? "audio" : "sub") }.map { track in
            let language = track.lang.flatMap { Locale.current.localizedString(forLanguageCode: $0) ?? $0 }
            let name = track.title ?? language ?? (kind == .audio ? "Audio \(track.id)" : "Subtitle \(track.id)")
            let label = [name, track.codec?.uppercased()].compactMap { $0 }.joined(separator: " · ")
            return MediaStream(id: track.id, kind: kind, label: label, codec: track.codec, selected: track.selected)
        }
    }
    var chapters: [Chapter] { item?.chapters ?? [] }

    /// The intro or credits currently on screen.
    var marker: Marker? {
        guard hasStarted, error == nil, duration > 0, upNextCountdown == nil else { return nil }
        return item?.activeMarker(at: Int(position * 1000), duration: Int((duration * 1000).rounded()), supplementalIntros: supplementalIntros)
    }

    private func refreshIntros() {
        introTask?.cancel()
        supplementalIntros = []
        guard useIntroDB, let server, let item, !item.hasIntro, item.versions.indices.contains(version) else { return }
        let show = item.grandparentRatingKey.flatMap { app?.index[$0] }
        let duration = item.versions[version].duration ?? item.duration
        introTask = Task {
            let intros = await TheIntroDB.shared.intros(for: item, duration: duration, indexedShow: show, provider: server)
            guard !Task.isCancelled else { return }
            supplementalIntros = intros
        }
    }

    private init() {
        volume = defaults.object(forKey: "volume") as? Double ?? 100
        quality = defaults.string(forKey: "quality").flatMap(PlaybackQuality.init) ?? .original
        setUpRemoteCommands()
    }

    // MARK: Starting and stopping

    /// Opens the player window with `item`. `queue` holds what follows; without one,
    /// episodes continue with the next episode.
    func play(_ item: MediaItem, on server: any MediaProvider, app: AppModel, queue: [MediaItem] = [], fromStart: Bool = false, copy: Copy? = nil) {
        self.app = app
        if let old = self.item { finish(old) }
        self.server = server
        self.queue = queue
        begin(item, at: fromStart ? 0 : Double(item.viewOffset ?? 0) / 1000, copy: copy, resumeDetail: !fromStart && item.viewOffset == nil && server.personal == nil)
        NotificationCenter.default.post(name: .openPlayerWindow, object: nil)
    }

    private func begin(_ item: MediaItem, at start: Double, copy: Copy? = nil, resumeDetail: Bool = false) {
        resetState()
        self.item = copy?.item ?? item
        version = copy?.version ?? 0
        copies = []
        position = start
        duration = Double(item.duration ?? 0) / 1000
        expectSize()
        loadTask?.cancel()
        loadTask = Task {
            guard let server else { return }
            do {
                // List entries leave out streams, chapters and markers, so this also fills those in.
                let copies = try await app?.copies(of: item) ?? []
                try Task.checkCancellation()
                guard let chosen = copies.first(where: { $0.id == copy?.id }) ?? copies.first else { throw FoyerError.playback("The server has no playable file for “\(item.title)”.") }
                self.copies = copies
                self.item = chosen.item
                version = chosen.version
                refreshIntros()
                expectSize()
                chooseInitialStreams()
                if resumeDetail, let offset = chosen.item.viewOffset { position = Double(offset) / 1000 }
                try await open(at: position)
                startHeartbeat()
                next = queue.first
                // The copy that was asked for knows its series best; another library may hold fewer episodes.
                if next == nil, item.kind == .episode { next = try? await server.nextEpisode(after: item.parentRatingKey == nil ? chosen.item : item) }
            } catch is CancellationError {} catch { self.error = error.localizedDescription; isBuffering = false }
        }
    }

    /// The server knows the picture's shape, so the window can take it before the first frame.
    private func expectSize() {
        guard let item, item.versions.indices.contains(version), let w = item.versions[version].width, let h = item.versions[version].height, w > 0, h > 0 else { return }
        videoSize = CGSize(width: w, height: h)
    }

    private func resetState() {
        introTask?.cancel(); introTask = nil; supplementalIntros = []
        error = nil; source = nil; next = nil; tracks = []
        position = 0; cachedUntil = 0; hasStarted = false; isBuffering = true; isPaused = false
        upNextCountdown = nil; dismissedUpNext = false; countdown?.cancel()
        audioDelay = 0; subtitleDelay = 0; pendingSeek = nil
    }

    private func open(at start: Double, paused: Bool = false) async throws {
        guard let server, let item else { return }
        let source = try await server.playbackSource(for: item, media: version, part: 0, quality: quality)
        try Task.checkCancellation()
        self.source = source
        let core = core ?? makeCore()
        self.core = core
        guard core.isReady else { throw FoyerError.playback("The video engine couldn't start.") }
        core.load(source.url, start: start, paused: paused)
    }

    private func makeCore() -> MPVCore {
        var options = ["volume": String(volume), "mute": isMuted ? "yes" : "no", "speed": String(speed), "sub-pos": liftsSubtitles ? "84" : "100"]
        if defaults.object(forKey: "hdr") as? Bool ?? true, (NSScreen.main?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 1 {
            options["target-colorspace-hint"] = "yes"
            // macOS maps HDR to the display itself. Letting mpv compress peaks first dims it twice.
            options["hdr-compute-peak"] = "no"
        }
        if let roots = TrustStore.pemFile { options["tls-verify"] = "yes"; options["tls-ca-file"] = roots }
        options.merge(Self.subtitleOptions()) { $1 }
        return MPVCore(options: options) { [weak self] event in Task { @MainActor in self?.receive(event) } }
    }

    static func subtitleOptions() -> [String: String] {
        let defaults = UserDefaults.standard
        let size = defaults.object(forKey: "subtitleSize") as? Double ?? 1
        let color = defaults.string(forKey: "subtitleColor") ?? "#FFFFFF"
        let box = defaults.bool(forKey: "subtitleBackground")
        return ["sub-font": "SF Pro Display", "sub-font-size": String(Int(44 * size)), "sub-color": color, "sub-border-size": box ? "0" : "2.4",
                "sub-border-style": box ? "background-box" : "outline-and-shadow", "sub-back-color": box ? "#B0000000" : "#00000000", "sub-margin-y": "44"]
    }

    func applySubtitleStyle() { Self.subtitleOptions().forEach { core?.set($0, $1) } }

    /// Stops playback and releases the video engine.
    func stop() {
        guard let item else { return }
        finish(item)
        loadTask?.cancel(); heartbeat?.cancel(); countdown?.cancel()
        core?.shutdown()
        core = nil
        self.item = nil
        server = nil; copies = []; queue = []
        resetState()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        allowSleep(true)
        let app = app
        Task { await app?.refreshHome() }
    }

    /// Tells the server where this item ended up. The values are captured now because the
    /// request outlives the state that's about to be replaced.
    private func finish(_ item: MediaItem) {
        guard let server, let source else { return }
        let time = Int(position * 1000), length = Int(duration * 1000)
        Task {
            try? await server.reportTimeline(item: item, state: .stopped, time: time, duration: length, session: source.sessionID)
            if source.method == .transcode { await server.personal?.stopTranscode(session: source.sessionID) }
        }
    }

    func playNext() {
        guard let next, let item else { return }
        finish(item)
        if !queue.isEmpty { queue.removeFirst() }
        begin(next, at: 0)
    }

    // MARK: Transport

    func togglePause() { setPaused(!isPaused) }
    func setPaused(_ paused: Bool) { core?.set("pause", paused) }

    func seek(to seconds: Double, exact: Bool = false) {
        let target = max(0, min(seconds, max(0, duration - 0.5)))
        position = target
        pendingSeek = target
        core?.command("seek", String(target), exact ? "absolute+exact" : "absolute")
        if target < duration - 1 { dismissedUpNext = false; cancelUpNext(dismiss: false) }
        updateNowPlaying()
    }

    func skip(_ seconds: Double) { seek(to: position + seconds) }

    func skipMarker() {
        guard let marker else { return }
        if marker.kind == .credits, marker.isFinal, next != nil { playNext() }
        else { seek(to: Double(marker.end) / 1000, exact: marker.kind == .intro) }
    }

    func stepChapter(_ direction: Int) {
        let starts = chapters.map { Double($0.start) / 1000 }
        guard !starts.isEmpty else { return skip(Double(direction) * 60) }
        // Going back within the first seconds of a chapter means the previous one.
        let target = direction > 0 ? starts.first { $0 > position + 0.5 } : starts.last { $0 < position - 3 }
        seek(to: target ?? (direction > 0 ? duration : 0))
    }

    func nudgeVolume(_ amount: Double) { isMuted = false; volume = max(0, min(130, volume + amount)) }

    func stepSpeed(_ direction: Int) {
        let steps = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
        let i = steps.firstIndex { $0 >= speed } ?? 2
        speed = steps[max(0, min(steps.count - 1, i + direction))]
    }

    private func applyFill() {
        core?.set("panscan", fill == .crop ? 1.0 : 0.0)
        core?.set("keepaspect", fill != .stretch)
    }

    // MARK: Streams

    private func chooseInitialStreams() {
        audioID = (audioStreams.first(where: \.selected) ?? audioStreams.first)?.id
        subtitleID = subtitleStreams.first(where: \.selected)?.id
    }

    func selectAudio(_ stream: MediaStream) {
        audioID = stream.id
        if part?.streams(.audio).isEmpty == true { core?.set("aid", String(stream.id)); return }
        changeStreams(audio: stream.id)
    }

    func selectSubtitle(_ stream: MediaStream?) {
        subtitleID = stream?.id
        if part?.streams(.subtitle).isEmpty == true { core?.set("sid", stream.map { String($0.id) } ?? "no"); return }
        changeStreams(subtitle: stream?.id ?? 0)
    }

    func cycleSubtitle() {
        let options: [MediaStream?] = [nil] + subtitleStreams.map(Optional.some)
        let i = options.firstIndex { $0?.id == subtitleID } ?? 0
        selectSubtitle(options[(i + 1) % options.count])
    }

    private func changeStreams(audio: Int? = nil, subtitle: Int? = nil) {
        guard let server, let part else { return }
        if source?.method == .directPlay { applyStreams() }
        Task {
            // Saving the choice on the server also makes it stick for other Plex apps.
            try? await server.personal?.selectStreams(part: part.id, audio: audio, subtitle: subtitle)
            // A converted stream has its audio and subtitles baked in, so start a new one.
            if source?.method == .transcode { await reopen() }
        }
    }

    /// Maps the chosen Plex streams onto mpv's track numbers.
    private func applyStreams() {
        guard source?.method == .directPlay else { return }
        func trackID(_ stream: MediaStream, _ type: String) -> Int? {
            if part?.streams(stream.kind).isEmpty == true { return stream.id }
            if stream.key != nil {
                let url = source?.externalSubtitles.first { $0.streamID == stream.id }?.url.absoluteString
                return tracks.first { $0.type == type && $0.externalFilename == url }?.id
            }
            return tracks.first { $0.type == type && $0.external != true && $0.ffIndex == stream.index }?.id
        }
        if let stream = audioStreams.first(where: { $0.id == audioID }), let id = trackID(stream, "audio") { core?.set("aid", String(id)) }
        if let stream = subtitleStreams.first(where: { $0.id == subtitleID }) {
            if let id = trackID(stream, "sub") { core?.set("sid", String(id)) }
        } else { core?.set("sid", "no") }
    }

    func selectQuality(_ quality: PlaybackQuality) {
        guard quality != self.quality else { return }
        self.quality = quality
        defaults.set(quality.rawValue, forKey: "quality")
        Task { await reopen() }
    }

    var copy: Copy? { copies.first { $0.item.ratingKey == item?.ratingKey && $0.version == version } }

    func selectCopy(_ copy: Copy) {
        guard copy.id != self.copy?.id else { return }
        item = copy.item
        version = copy.version
        refreshIntros()
        chooseInitialStreams()
        Task { await reopen() }
    }

    private func reopen() async {
        let old = source, at = position, paused = isPaused
        isBuffering = true
        do {
            try await open(at: at, paused: paused)
            if let old, old.method == .transcode { await server?.personal?.stopTranscode(session: old.sessionID) }
        } catch { self.error = error.localizedDescription }
    }

    func retry() {
        guard let item else { return }
        begin(item, at: position, copy: copy)
    }

    // MARK: Events

    private func receive(_ event: MPVEvent) {
        guard item != nil else { return }
        switch event {
        case .loaded:
            hasStarted = true
            error = nil
            source?.externalSubtitles.forEach { core?.command("sub-add", $0.url.absoluteString, "auto", $0.title, $0.language ?? "") }
            applyStreams()
            applyFill()
            updateNowPlaying()
        case .tracks(let tracks):
            self.tracks = tracks
            if part?.streams(.audio).isEmpty == true { audioID = tracks.first { $0.type == "audio" && $0.selected }?.id }
            if part?.streams(.subtitle).isEmpty == true { subtitleID = tracks.first { $0.type == "sub" && $0.selected }?.id }
            // Sidecar subtitles turn up a moment after the file itself.
            if hasStarted { applyStreamsIfNeeded() }
        case .time(let seconds):
            // Ignore positions from before a seek lands, or the scrubber jumps back.
            if let target = pendingSeek { if abs(seconds - target) > 5 { return }; pendingSeek = nil }
            position = seconds
            considerUpNext()
        case .duration(let seconds): if seconds > 0 { duration = seconds; updateNowPlaying() }
        case .paused(let paused):
            isPaused = paused
            allowSleep(paused)
            updateNowPlaying()
            report(paused ? .paused : .playing)
        case .buffering(let buffering): isBuffering = buffering
        case .cached(let seconds): cachedUntil = seconds
        case .size(let size): videoSize = size
        case .ended: ended()
        case .failed(let why):
            isBuffering = false
            error = "This file wouldn't play (\(why))."
        }
    }

    private func applyStreamsIfNeeded() {
        let wanted = subtitleStreams.first { $0.id == subtitleID }
        guard wanted?.key != nil, tracks.first(where: { $0.type == "sub" && $0.selected })?.external != true else { return }
        applyStreams()
    }

    private func ended() {
        if next != nil, defaults.object(forKey: "autoplay") as? Bool ?? true, !dismissedUpNext { playNext() }
        else { NotificationCenter.default.post(name: .closePlayerWindow, object: nil) }
    }

    // MARK: Up next

    private func considerUpNext() {
        guard next != nil, upNextCountdown == nil, !dismissedUpNext, duration > 60 else { return }
        guard defaults.object(forKey: "autoplay") as? Bool ?? true else { return }
        let credits = item?.markers.last { $0.kind == .credits }
        let start = credits.map { Double($0.start) / 1000 } ?? (duration - 25)
        guard position >= start, position < duration else { return }
        upNextCountdown = 10
        countdown = Task {
            while let left = upNextCountdown, left > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                if !isPaused { upNextCountdown = left - 1 }
            }
            if !Task.isCancelled { playNext() }
        }
    }

    func cancelUpNext(dismiss: Bool = true) {
        countdown?.cancel()
        upNextCountdown = nil
        if dismiss { dismissedUpNext = true }
    }

    // MARK: Reporting

    private func startHeartbeat() {
        heartbeat?.cancel()
        heartbeat = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled { report(isPaused ? .paused : (isBuffering ? .buffering : .playing)) }
            }
        }
    }

    private func report(_ state: PlaybackState) {
        guard hasStarted, let server, let item, let source, duration > 0 else { return }
        let time = Int(position * 1000), length = Int(duration * 1000)
        Task { try? await server.reportTimeline(item: item, state: state, time: time, duration: length, session: source.sessionID) }
    }

    private func allowSleep(_ allow: Bool) {
        if allow, let block = sleepBlock { ProcessInfo.processInfo.endActivity(block); sleepBlock = nil }
        else if !allow, sleepBlock == nil {
            sleepBlock = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Playing video")
        }
    }

    // MARK: Media keys and Now Playing

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping (PlayerModel) -> Void) {
            command.addTarget { _ in
                MainActor.assumeIsolated {
                    guard PlayerModel.shared.isActive else { return .noActionableNowPlayingItem }
                    action(.shared)
                    return .success
                }
            }
        }
        on(center.playCommand) { $0.setPaused(false) }
        on(center.pauseCommand) { $0.setPaused(true) }
        on(center.togglePlayPauseCommand) { $0.togglePause() }
        on(center.nextTrackCommand) { $0.playNext() }
        on(center.previousTrackCommand) { $0.seek(to: 0) }
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.preferredIntervals = [10]
        on(center.skipForwardCommand) { $0.skip(10) }
        on(center.skipBackwardCommand) { $0.skip(-10) }
        center.changePlaybackPositionCommand.addTarget { event in
            guard let time = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            return MainActor.assumeIsolated { PlayerModel.shared.seek(to: time); return .success }
        }
    }

    private func updateNowPlaying() {
        guard let item else { return }
        let center = MPNowPlayingInfoCenter.default()
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title, MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position, MPNowPlayingInfoPropertyPlaybackRate: isPaused ? 0 : speed,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        if item.kind == .episode { info[MPMediaItemPropertyArtist] = item.grandparentTitle; info[MPMediaItemPropertyAlbumTitle] = item.episodeCode }
        if let art = center.nowPlayingInfo?[MPMediaItemPropertyArtwork], center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == item.title {
            info[MPMediaItemPropertyArtwork] = art
        } else if let url = server?.imageURL(item.poster, width: 600, height: 900, fit: false) {
            Task {
                guard let image = await ImageStore.shared.image(url), self.item?.ratingKey == item.ratingKey else { return }
                center.nowPlayingInfo?[MPMediaItemPropertyArtwork] = Self.nowPlayingArtwork(image)
            }
        }
        center.nowPlayingInfo = info
        center.playbackState = isPaused ? .paused : .playing
    }

    /// MediaPlayer calls the artwork closure on its own queue, so it must not be main-actor code.
    private nonisolated static func nowPlayingArtwork(_ image: CGImage) -> MPMediaItemArtwork {
        let size = CGSize(width: image.width, height: image.height)
        return MPMediaItemArtwork(boundsSize: size) { _ in NSImage(cgImage: image, size: size) }
    }
}

extension Notification.Name {
    static let openPlayerWindow = Notification.Name("FoyerOpenPlayer")
    static let closePlayerWindow = Notification.Name("FoyerClosePlayer")
}

/// Playback facts for the ⌘I overlay.
struct PlaybackStats {
    var rows: [(String, String)]

    private static func codec(_ name: String) -> String { ["hevc": "HEVC", "h264": "H.264", "truehd": "TrueHD", "eac3": "Dolby Digital+", "ac3": "Dolby Digital", "opus": "Opus"][name] ?? name.uppercased() }

    /// What the screen is really showing, so it's plain whether HDR is on.
    private static func display(_ core: MPVCore?) -> String {
        guard let core, core.layer.wantsExtendedDynamicRangeContent else { return "SDR" }
        let headroom = NSApp.windows.first { $0.identifier?.rawValue == "player" }?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1
        return headroom > 1 ? String(format: "HDR · highlights up to %.1f× white", headroom) : "HDR, but this screen has no headroom right now"
    }

    /// What really leaves the Mac, which can have fewer channels than the file.
    private static func sound(_ core: MPVCore?) -> String {
        guard let channels = core?.string("audio-out-params/hr-channels"), !channels.isEmpty else { return "–" }
        return [channels, core?.string("audio-out-params/samplerate").map { "\($0) Hz" }].compactMap { $0 }.joined(separator: " · ")
    }

    init(_ player: PlayerModel) {
        let core = player.core
        func value(_ name: String) -> String? { core?.string(name).flatMap { $0.isEmpty ? nil : $0 } }
        let size = [value("video-params/w"), value("video-params/h")].compactMap { $0 }.joined(separator: "×")
        let rate = value("container-fps").flatMap(Double.init).map { String(format: "%.3f fps", $0) }
        let bitrate = value("video-bitrate").flatMap(Double.init).map { String(format: "%.1f Mbps", $0 / 1e6) }
        rows = [
            ("Delivery", player.source?.method.rawValue ?? "–"),
            ("Video", [value("current-tracks/video/codec").map(Self.codec), size, rate, bitrate].compactMap { $0 }.joined(separator: " · ")),
            ("Colour", [value("video-params/primaries"), value("video-params/gamma"), value("video-params/pixelformat")].compactMap { $0 }.joined(separator: " · ")),
            ("Display", Self.display(core)),
            ("Decoder", value("hwdec-current").map { $0 == "no" ? "Software" : $0 } ?? "–"),
            ("Audio", [value("current-tracks/audio/codec").map(Self.codec), value("audio-params/hr-channels"), value("audio-params/samplerate").map { "\($0) Hz" }].compactMap { $0 }.joined(separator: " · ")),
            ("Sound out", Self.sound(core)),
            ("Dropped frames", value("frame-drop-count") ?? "0"),
            ("Buffered", String(format: "%.0f s", max(0, player.cachedUntil - player.position))),
        ]
    }
}
