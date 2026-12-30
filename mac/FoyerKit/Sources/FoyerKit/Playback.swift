import Foundation

public enum PlaybackQuality: String, CaseIterable, Codable, Sendable, Identifiable {
    case original, p2160 = "2160", p1080High = "1080h", p1080 = "1080", p720 = "720", p480 = "480"
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .original: "Original"
        case .p2160: "4K · 40 Mbps"
        case .p1080High: "1080p · 20 Mbps"
        case .p1080: "1080p · 8 Mbps"
        case .p720: "720p · 4 Mbps"
        case .p480: "480p · 1.5 Mbps"
        }
    }

    public var limits: (kbps: Int, resolution: String)? {
        switch self {
        case .original: nil
        case .p2160: (40_000, "3840x2160")
        case .p1080High: (20_000, "1920x1080")
        case .p1080: (8_000, "1920x1080")
        case .p720: (4_000, "1280x720")
        case .p480: (1_500, "854x480")
        }
    }
}

/// What the player should open, and how it got there.
public struct PlaybackSource: Sendable, Hashable {
    public enum Method: String, Sendable { case directPlay = "Direct play", transcode = "Converting on the server" }
    public var url: URL
    public var method: Method
    public var sessionID: String
    /// Sidecar subtitle files that aren't inside the media itself, with their Plex stream ids.
    public var externalSubtitles: [ExternalSubtitle]

    public struct ExternalSubtitle: Sendable, Hashable { public var streamID: Int; public var url: URL; public var title: String; public var language: String? }
}

extension PlexServer {
    static func transcodeQuery(ratingKey: String, media: Int, part: Int, quality: PlaybackQuality, session: String,
                               isLocal: Bool) -> [(String, String?)] {
        let limits = quality.limits
        // No offset: the playlist covers the whole film and the player seeks within it, as Plex's own web client does.
        return [
            ("path", "/library/metadata/\(ratingKey)"),
            ("mediaIndex", String(media)), ("partIndex", String(part)),
            ("protocol", "hls"),
            ("directPlay", "0"), ("directStream", limits == nil ? "1" : "0"), ("directStreamAudio", "1"),
            ("videoBitrate", limits.map { String($0.kbps) }), ("videoResolution", limits?.resolution),
            ("videoQuality", "100"), ("subtitles", "burn"), ("advancedSubtitles", "burn"),
            ("location", isLocal ? "lan" : "wan"), ("mediaBufferSize", "102400"),
            ("transcodeSessionId", session), ("session", session),
        ]
    }

    static let transcodeProfile =
        "add-transcode-target(type=videoProfile&context=streaming&protocol=hls&container=mpegts"
        + "&videoCodec=h264&audioCodec=aac,ac3,eac3&replace=true)"

    /// mpv plays practically anything, so original quality is always the untouched file.
    /// Lower qualities ask the server to convert.
    public func playbackSource(for item: MediaItem, media: Int, part: Int = 0, quality: PlaybackQuality) async throws -> PlaybackSource {
        guard item.versions.indices.contains(media), item.versions[media].parts.indices.contains(part) else {
            throw FoyerError.playback("The server has no playable file for “\(item.title)”.")
        }
        let file = item.versions[media].parts[part]
        if quality == .original {
            let session = UUID().uuidString.lowercased()
            let subtitles = file.streams(.subtitle).compactMap { s -> PlaybackSource.ExternalSubtitle? in
                guard let key = s.key else { return nil }
                return .init(streamID: s.id, url: url(key, authenticated: true), title: s.label, language: s.languageTag)
            }
            return PlaybackSource(url: url(file.key, authenticated: true), method: .directPlay, sessionID: session, externalSubtitles: subtitles)
        }

        return try await streamingSource(for: item, media: media, part: part, quality: quality)
    }

    /// For native players which cannot open the original container. With no bitrate
    /// limit Plex may repackage the original video into HLS without transcoding.
    public func streamingSource(for item: MediaItem, media: Int, part: Int = 0, quality: PlaybackQuality) async throws -> PlaybackSource {
        guard item.versions.indices.contains(media), item.versions[media].parts.indices.contains(part) else {
            throw FoyerError.playback("The server has no playable file for “\(item.title)”.")
        }
        let session = UUID().uuidString.lowercased()
        let query = Self.transcodeQuery(ratingKey: item.ratingKey, media: media, part: part, quality: quality,
                                        session: session, isLocal: isLocal)
        let headers = ["X-Plex-Session-Identifier": session, "X-Plex-Client-Profile-Name": "Generic",
                       "X-Plex-Client-Profile-Extra": Self.transcodeProfile]
        let decision = try await container("/video/:/transcode/universal/decision", query, extraHeaders: headers)
        // 1xxx is yes; anything from 2000 up is a refusal with a readable reason.
        if let code = decision.generalDecisionCode, code >= 2000 {
            throw FoyerError.playback(decision.transcodeDecisionText ?? decision.generalDecisionText ?? "The server can't convert this file.")
        }
        // The player can't send headers with the playlist, so identity travels in the query.
        let asQuery = identity.headers.filter { $0.key.hasPrefix("X-Plex") }.merging(headers) { $1 }
            .sorted { $0.key < $1.key }.map { ($0.key, Optional($0.value)) }
        return PlaybackSource(url: url("/video/:/transcode/universal/start.m3u8", query + asQuery, authenticated: true),
                              method: .transcode, sessionID: session, externalSubtitles: [])
    }

    public func stopTranscode(session: String) async {
        try? await send("GET", "/video/:/transcode/universal/stop", [("session", session)])
    }

    public typealias PlayState = PlaybackState

    public func reportTimeline(item: MediaItem, state: PlayState, time: Int, duration: Int, session: String) async throws {
        try await send("POST", "/:/timeline", [
            ("ratingKey", item.ratingKey), ("key", "/library/metadata/\(item.ratingKey)"),
            ("state", state.rawValue), ("time", String(max(0, time))), ("duration", String(duration)),
        ], extraHeaders: ["X-Plex-Session-Identifier": session])
    }

    /// The frame shown above the scrubber.
    public func scrubThumbnailURL(part: MediaPart, at milliseconds: Int) -> URL? {
        guard part.hasScrubThumbnails else { return nil }
        return url("/library/parts/\(part.id)/indexes/sd/\(milliseconds / 1000 * 1000)", authenticated: true)
    }

}

extension MediaProvider {
    /// The episode after this one, crossing season boundaries.
    public func nextEpisode(after item: MediaItem) async throws -> MediaItem? {
        guard item.kind == .episode, let show = item.grandparentRatingKey, let season = item.parentRatingKey else { return nil }
        let episodes = try await children(season)
        if let i = episodes.firstIndex(where: { $0.ratingKey == item.ratingKey }), i + 1 < episodes.count { return episodes[i + 1] }
        let seasons = try await children(show).filter { $0.kind == .season && ($0.index ?? 0) > 0 }
        guard let s = seasons.firstIndex(where: { $0.ratingKey == season }), s + 1 < seasons.count else { return nil }
        return try await children(seasons[s + 1].ratingKey).first
    }
}
