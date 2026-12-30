@preconcurrency import AVKit
import FoyerKit
import Observation

/// One active renderer. Original never asks Plex to change the file. Native
/// playback can fall back to local mpv at the same position, never to a bitrate cap.
@MainActor @Observable
final class CinemaSession {
    let player = AVPlayer()
    private(set) var item: MediaItem?
    private(set) var copy: Copy?
    private(set) var versions: [Copy] = []
    private(set) var next: MediaItem?
    private(set) var position = 0.0
    private(set) var duration = 0.0
    private(set) var waiting = true
    private(set) var ready = false
    private(set) var paused = false
    private(set) var finished = false
    private(set) var message: String?
    private(set) var quality = PlaybackQuality.original
    private(set) var audioID: Int?
    private(set) var subtitleID: Int?
    private(set) var nativeAudio: AVMediaSelectionGroup?
    private(set) var nativeSubtitles: AVMediaSelectionGroup?
    private(set) var playbackPath = ""
    private(set) var nativeSelectionChanged = 0
    private var intros: [Marker] = []
    private var source: PlaybackSource?
    private var activePart = 0
    private var partOffset = 0.0
    private var queue: [MediaItem] = []
    private var speed: Float = 1
    private(set) var local: LocalVideo?
    private(set) var localTracks: [LocalVideo.Track] = []
    private(set) var preferMPV = UserDefaults.standard.bool(forKey: "preferMPV")
    private var localFallback = false
    private var forcedTrack: (MediaStream.Kind, Int?)?
    private var localInfo = ""
    var decoderInfo: String { localInfo }
    @ObservationIgnored private var startup: Task<Void, Never>?
    @ObservationIgnored private var lastInfoUpdate = Date.distantPast
    private var opened = false
    private var generation = UUID()
    private var server: (any MediaProvider)?
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var trackTask: Task<Void, Never>?
    @ObservationIgnored private var introTask: Task<Void, Never>?
    @ObservationIgnored private var nextTask: Task<Void, Never>?
    @ObservationIgnored private var reporting: Task<Void, Never>?

    var canTranscode: Bool { server is PlexServer }
    var rate: Float { speed }
    var activeMarker: Marker? {
        guard ready, !finished, message == nil, duration > 0 else { return nil }
        return item?.activeMarker(at: Int(position * 1000), duration: Int((duration * 1000).rounded()), supplementalIntros: intros)
    }
    var part: MediaPart? {
        guard let copy, copy.media.parts.indices.contains(activePart) else { return nil }
        return copy.media.parts[activePart]
    }
    var audio: [MediaStream] { part?.streams(.audio) ?? [] }
    var subtitles: [MediaStream] { part?.streams(.subtitle) ?? [] }

    func start(_ request: CinemaRequest, app: AppModel) {
        guard !opened else { return }
        opened = true
        self.app = app
        server = app.server
        queue = request.queue
        if canTranscode {
            quality = PlaybackQuality(rawValue: UserDefaults.standard.string(forKey: "quality") ?? "") ?? .original
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        begin(request.item, selected: request.copy, restart: request.restart)
    }

    private func playable(_ requested: MediaItem, on server: any MediaProvider) async throws -> MediaItem {
        if requested.isPlayable { return requested }
        if requested.kind == .show {
            let detail = try await server.item(requested.ratingKey)
            if let next = detail.onDeck?.items.first { return next }
            let seasons = try await server.children(detail.ratingKey)
            for season in seasons.sorted(by: { ($0.index ?? 0) != 0 && ($1.index ?? 0) == 0 }) {
                try Task.checkCancellation()
                if let first = try await server.children(season.ratingKey).first { return first }
            }
        } else if requested.kind == .season {
            let rows = try await server.children(requested.ratingKey)
            if let first = rows.first(where: { !$0.isWatched }) ?? rows.first { return first }
        }
        throw FoyerError.playback("No episodes are available.")
    }

    private func begin(_ requested: MediaItem, selected: Copy? = nil, restart: Bool) {
        retire()
        let id = generation
        item = requested
        versions = []
        next = nil
        copy = nil
        position = 0
        duration = 0
        paused = false
        nextTask?.cancel()
        introTask?.cancel()
        intros = []
        loadTask = Task {
            do {
                guard let server, let app else { throw FoyerError.playback("No library connected.") }
                let target = try await playable(requested, on: server)
                let files = try await app.copies(of: target)
                guard generation == id, !Task.isCancelled else { return }
                guard let file = files.first(where: { $0.id == selected?.id }) ?? selected ?? files.first else {
                    throw FoyerError.playback("This title has no playable versions.")
                }
                versions = files
                let offset = restart ? 0 : (target.viewOffset ?? file.item.viewOffset ?? 0)
                prepare(file, at: Double(offset) / 1000)
                next = queue.first
                if next == nil, target.kind == .episode {
                    nextTask = Task {
                        let pending = try? await server.nextEpisode(after: target.parentRatingKey == nil ? file.item : target)
                        if !Task.isCancelled { next = pending }
                    }
                }
                try await open(id: id)
            } catch { handle(error, id: id) }
        }
    }

    private func prepare(_ file: Copy, at seconds: Double) {
        copy = file
        item = file.item
        duration = Double(file.media.duration ?? file.item.duration ?? 0) / 1000
        position = max(0, seconds)
        activePart = 0
        partOffset = 0
        for (i, part) in file.media.parts.dropLast().enumerated() {
            guard let ms = part.duration, seconds >= partOffset + Double(ms)/1000 else { break }
            partOffset += Double(ms) / 1000
            activePart = i + 1
        }
        audioID = (audio.first(where: \.selected) ?? audio.first)?.id
        subtitleID = subtitles.first(where: \.selected)?.id
        forcedTrack = nil
        introTask?.cancel()
        intros = []
        if let server, server.id != "foyer-demo", !file.item.hasIntro, UserDefaults.standard.object(forKey: "useIntroDB") as? Bool ?? true {
            let show = file.item.grandparentRatingKey.flatMap { app?.index[$0] }
            introTask = Task {
                let extra = await TheIntroDB.shared.intros(for: file.item, duration: file.media.duration ?? file.item.duration,
                                                           indexedShow: show, provider: server)
                if !Task.isCancelled { intros = extra }
            }
        }
    }

    private func open(id: UUID) async throws {
        guard let file = copy, let server else { throw FoyerError.playback("The video could not be opened.") }
        guard let part else { throw FoyerError.playback("This version has no playable part.") }
        let path = PhonePlaybackPath.choose(media: file.media, part: part, quality: quality,
                                            hasExternalSubtitle: part.streams(.subtitle).contains { $0.key != nil })
        // Plex's .original method returns its authenticated library part URL.
        // Its HLS endpoint is only for an explicit bandwidth limit.
        let src = try await server.playbackSource(for: file.item, media: file.version,
                                                  part: activePart, quality: quality)
        guard id == generation, !Task.isCancelled else {
            if src.method == .transcode { await server.personal?.stopTranscode(session: src.sessionID) }
            return
        }
        source = src
        if src.method == .directPlay && (preferMPV || localFallback || path == .local) {
            openLocal(src, id: id)
            return
        }
        playbackPath = src.method == .directPlay ? "Direct play · AVPlayer" : "Plex HLS · " + quality.label
        let video = AVPlayerItem(url: src.url)
        player.replaceCurrentItem(with: video)
        // Await readiness before applying a resume seek. Seeking a pending HLS
        // playlist can otherwise briefly start the episode at zero.
        let deadline = ContinuousClock.now.advanced(by: .seconds(55))
        while video.status == .unknown {
            try await Task.sleep(for: .milliseconds(150))
            guard generation == id else { return }
            if ContinuousClock.now >= deadline { throw FoyerError.playback("The stream took too long to start.") }
        }
        guard video.status == .readyToPlay else { throw FoyerError.playback("This stream could not be decoded.") }
        let actual = video.duration.seconds
        if actual.isFinite, actual > 0, file.media.parts.count == 1 { duration = actual }
        var offset = max(0, position - partOffset)
        if actual.isFinite, actual > 0, offset >= actual { offset = 0; position = partOffset }
        if offset > 0 { await player.seek(to: CMTime(seconds: offset, preferredTimescale: 600)) }
        guard id == generation, !Task.isCancelled else { return }
        ready = true
        waiting = false
        if !paused { player.playImmediately(atRate: speed) }
        trackTask = Task {
            let audio = try? await video.asset.loadMediaSelectionGroup(for: .audible)
            let subs = try? await video.asset.loadMediaSelectionGroup(for: .legible)
            guard id == generation, !Task.isCancelled else { return }
            nativeAudio = audio
            nativeSubtitles = subs
        }
    }

    private func openLocal(_ src: PlaybackSource, id: UUID) {
        playbackPath = "Direct play · mpv"
        let engine = LocalVideo { [weak self] event in
            guard let self, self.generation == id else { return }
            self.receive(event)
        }
        local = engine
        let video = part?.streams(.video).first
        let hdr = video?.isHDR == true || video?.doviProfile != nil || copy?.quality.range == .hdr || copy?.quality.range == .dolbyVision
        engine.load(url: src.url, start: max(0, position - partOffset), paused: paused, hdr: hdr)
        startup = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(55)) } catch { return }
            guard let self, self.generation == id, !self.ready else { return }
            self.localFailure("The original stream took too long to start. Check the connection or choose a different version.")
        }
    }

    private func receive(_ event: LocalVideo.Event) {
        guard let engine = local else { return }
        switch event {
        case .loaded:
            startup?.cancel()
            ready = true
            waiting = false
            engine.speed(Double(speed))
            configureLocalTracks(engine)
            localInfo = engine.info
        case .position(let time):
            if time.isFinite && time >= 0 && ready { position = partOffset + time }
        case .duration(let length):
            if length.isFinite, length > 0, copy?.media.parts.count == 1 { duration = length }
        case .paused(let value): paused = value
        case .buffering(let value): if ready { waiting = value }
        case .tracks(let streams): localTracks = streams
        case .ended:
            guard ready, !finished else { return }
            completePart(autoplay: UserDefaults.standard.object(forKey: "autoPlayNext") as? Bool ?? true)
        case .failed:
            localFailure("Couldn’t play the original file on this iPhone. Try another version or choose a lower Plex quality.")
        }
    }

    private func localFailure(_ text: String) {
        retire()
        message = text
        waiting = false
    }

    /// Plex stream IDs are server-specific. Map metadata to the embedded tracks
    /// by order for initial preferences. The menus then use mpv's actual IDs.
    private func configureLocalTracks(_ engine: LocalVideo) {
        let audioChoice = forcedTrack?.0 == .audio ? forcedTrack?.1 : audioID
        if let index = audio.firstIndex(where: { $0.id == audioChoice }) {
            engine.select("audio", id: index + 1)
        }
        let selected = forcedTrack?.0 == .subtitle ? forcedTrack?.1 : subtitleID
        let internalSubs = subtitles.filter { $0.key == nil }
        let chosen = internalSubs.firstIndex { $0.id == selected }
        engine.select("sub", id: chosen.map { $0 + 1 })
        for sub in source?.externalSubtitles ?? [] {
            engine.addSubtitle(sub.url, title: sub.title, select: sub.streamID == selected)
        }
    }

    func chooseLocal(_ kind: String, id: Int?) {
        local?.select(kind, id: id)
    }

    func choosePlayer(_ value: Bool) {
        guard preferMPV != value else { return }
        preferMPV = value
        UserDefaults.standard.set(value, forKey: "preferMPV")
        if quality == .original { reload() }
    }

    func background() {
        if let local { paused = true; local.pause(true); sendProgress() }
    }

    private func handle(_ error: Error, id: UUID) {
        guard generation == id, !Task.isCancelled else { return }
        if quality == .original && source?.method == .directPlay && local == nil && !localFallback {
            reload(useLocal: true)
        } else {
            retire()
            waiting = false
            if let failure = error as? FoyerError, case .playback(let hint) = failure,
               !hint.contains("://"), !hint.contains("Token") { message = hint }
            else { message = "Couldn’t play this version. Try another one or check your connection." }
        }
    }

    func retry() {
        if copy != nil { reload() }
        else if let item { begin(item, restart: false) }
    }

    private func reload(useLocal: Bool = false, audio: Int? = nil, subtitle: Int? = nil) {
        retire()
        let id = generation
        localFallback = useLocal
        loadTask = Task {
            do {
                if let part, let personal = server?.personal, audio != nil || subtitle != nil {
                    try await personal.selectStreams(part: part.id, audio: audio, subtitle: subtitle)
                    guard id == generation, !Task.isCancelled else { return }
                    if let audio { audioID = audio }
                    if let subtitle { subtitleID = subtitle == 0 ? nil : subtitle }
                }
                try await open(id: id)
            } catch { handle(error, id: id) }
        }
    }

    func chooseQuality(_ choice: PlaybackQuality) {
        guard choice != quality else { return }
        quality = choice
        reload()
    }

    func chooseCopy(_ file: Copy) {
        guard file.id != copy?.id else { return }
        retire()
        prepare(file, at: position)
        reload()
    }

    func chooseTrack(_ stream: MediaStream?, kind: MediaStream.Kind) {
        if quality == .original {
            forcedTrack = (kind, stream?.id)
            reload(useLocal: true)
        } else if kind == .audio { reload(audio: stream?.id) }
        else { reload(subtitle: stream?.id ?? 0) }
    }

    func nativeSelected(_ option: AVMediaSelectionOption?, in group: AVMediaSelectionGroup) -> Bool {
        _ = nativeSelectionChanged
        return player.currentItem?.currentMediaSelection.selectedMediaOption(in: group) == option
    }

    func chooseNative(_ option: AVMediaSelectionOption?, in group: AVMediaSelectionGroup) {
        player.currentItem?.select(option, in: group)
        nativeSelectionChanged += 1
    }

    func chooseSpeed(_ rate: Float) {
        speed = rate
        if let local { local.speed(Double(rate)) }
        else if ready && !paused { player.rate = rate }
    }

    func toggle() {
        if finished { seek(0); paused = true }
        guard ready else { return }
        if let local { local.pause(!paused) }
        else if paused { player.playImmediately(atRate: speed) } else { player.pause() }
        paused.toggle()
        sendProgress()
    }

    func seek(_ seconds: Double) {
        let target = min(max(0, seconds), max(0, duration - 0.1))
        finished = false
        if let copy, copy.media.parts.count > 1 {
            let end = partOffset + Double(part?.duration ?? 0)/1000
            if target < partOffset || (target >= end && activePart + 1 < copy.media.parts.count) {
                prepare(copy, at: target)
                reload()
                return
            }
        }
        position = target
        if let local { local.seek(max(0, target - partOffset)); return }
        player.seek(to: CMTime(seconds: max(0, target - partOffset), preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func update() {
        if let local, ready {
            if Date.now.timeIntervalSince(lastInfoUpdate) > 2 {
                lastInfoUpdate = .now
                localInfo = local.info
            }
            return
        }
        guard ready, let video = player.currentItem, !finished else { return }
        if video.status == .failed || player.status == .failed { didFail(video); return }
        let t = player.currentTime().seconds
        if t.isFinite, t >= 0 { position = partOffset + t }
        let d = video.duration.seconds
        if d.isFinite, d > 0, copy?.media.parts.count == 1 { duration = d }
        paused = player.timeControlStatus == .paused
        waiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
    }

    func didFail(_ video: AVPlayerItem) {
        guard player.currentItem === video else { return }
        handle(FoyerError.playback("Playback stopped. Check your connection or try another version."), id: generation)
    }

    func reachedEnd(_ video: AVPlayerItem, autoplay: Bool) {
        guard ready, player.currentItem === video else { return }
        completePart(autoplay: autoplay)
    }

    private func completePart(autoplay: Bool) {
        if let copy, activePart + 1 < copy.media.parts.count {
            partOffset += Double(part?.duration ?? 0) / 1000
            position = partOffset
            activePart += 1
            paused = false
            reload()
            return
        }
        position = duration
        finished = true
        paused = true
        if autoplay, next != nil { playNext() }
        else { report(.stopped) }
    }

    func playNext() {
        guard let next else { return }
        if !queue.isEmpty { queue.removeFirst() }
        begin(next, restart: true)
    }

    func sendProgress() {
        guard ready, !finished else { return }
        report(paused ? .paused : waiting ? .buffering : .playing)
    }

    private func report(_ state: PlaybackState) {
        guard let server, let source, let item, duration > 0 else { return }
        let ms = Int(position * 1000), length = Int(duration * 1000)
        let old = reporting
        reporting = Task {
            await old?.value
            try? await server.reportTimeline(item: item, state: state, time: ms, duration: length, session: source.sessionID)
        }
    }

    private func retire() {
        generation = UUID()
        loadTask?.cancel()
        trackTask?.cancel()
        if !finished && ready { report(.stopped) }
        if let source, source.method == .transcode, let personal = server?.personal {
            Task { await personal.stopTranscode(session: source.sessionID) }
        }
        startup?.cancel()
        local?.stop()
        local = nil
        localTracks = []
        localInfo = ""
        player.pause()
        player.replaceCurrentItem(with: nil)
        playbackPath = ""
        source = nil
        nativeAudio = nil
        nativeSubtitles = nil
        message = nil
        localFallback = false
        ready = false
        waiting = true
        finished = false
    }

    func close() {
        retire()
        nextTask?.cancel()
        introTask?.cancel()
        opened = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
