import Foundation

/// "Original" always opens the original bytes. AVPlayer and the local decoder
/// differ only in how the phone renders them. A bitrate limit opts into Plex.
public enum PhonePlaybackPath: Equatable, Sendable {
    case native, local, plex

    public static func choose(media: MediaVersion, part: MediaPart, quality: PlaybackQuality,
                              hasExternalSubtitle: Bool) -> PhonePlaybackPath {
        guard quality == .original else { return .plex }
        guard !hasExternalSubtitle else { return .local }
        let file = part.file ?? part.key
        let ext = URLComponents(string: file)?.path as NSString?
        let container = (part.container ?? media.container ?? ext?.pathExtension ?? "").lowercased()
        let hls = container == "hls" || container == "m3u8"
        guard hls || ["mp4", "m4v", "mov"].contains(container) else { return .local }

        let video = part.streams(.video).first
        if video?.doviELPresent == true { return .local }
        if let profile = video?.doviProfile, profile != 5 && profile != 8 { return .local }
        if let chroma = video?.chromaSubsampling, ["422", "444"].contains(chroma.replacingOccurrences(of: ":", with: "")) {
            return .local
        }
        let depth = video?.bitDepth ?? 0
        let profile = (video?.profile ?? media.videoProfile ?? "").lowercased().replacingOccurrences(of: " ", with: "")
        switch (video?.codec ?? media.videoCodec)?.lowercased() {
        case "h264", "avc", "avc1":
            if depth > 8 || profile.contains("high10") || profile.contains("high422") || profile.contains("high444") { return .local }
        case "hevc", "h265", "hvc1", "hev1", "dvh1", "dvhe":
            if depth > 10 || profile.contains("main12") || profile.contains("422") || profile.contains("444") { return .local }
        case nil where hls: break // The manifest can declare the codecs at playback time.
        default: return .local
        }

        // Preserve the ability to select any track, including those not selected
        // when the file was indexed. Prefer part-level details over summary fields.
        let audio = part.streams(.audio)
        let codecs = audio.isEmpty ? [media.audioCodec] : audio.map(\.codec)
        for codec in codecs {
            guard let codec = codec?.lowercased() else { continue }
            if !["aac", "mp4a", "mp3", "ac3", "ac-3", "eac3", "e-ac-3", "ec-3", "alac"].contains(codec) {
                return .local
            }
        }
        for stream in part.streams(.subtitle) {
            guard stream.key?.isEmpty != false,
                  ["mov_text", "tx3g", "webvtt", "vtt", "wvtt", "stpp", "eia_608", "eia_708"].contains(stream.codec?.lowercased() ?? "") else {
                return .local
            }
        }
        return .native
    }
}

extension MediaVersion {
    /// Describes source metadata only. Presence of an enhancement layer does
    /// not establish whether it's MEL or FEL, or what a display will render.
    public var sourceVideoLabel: String {
        let video = parts.first?.streams(.video).first
        let codec = (video?.codec ?? videoCodec).map(Self.codecLabel)
        let depth = video?.bitDepth.flatMap { $0 > 0 ? "\($0)-bit" : nil }
        var range = video?.hdrTransferLabel
        if let video, video.doviPresent {
            let profile = video.doviProfile.map { " P\($0)" } ?? ""
            range = "Dolby Vision" + profile + (video.doviELPresent == true ? " + EL" : "")
        }
        let label = [resolutionLabel, codec, depth, range].compactMap { $0 }.joined(separator: " · ")
        return label.isEmpty ? "Video" : label
    }
}
