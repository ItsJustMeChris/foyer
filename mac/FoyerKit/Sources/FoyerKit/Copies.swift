import Foundation

/// How good one file is, from whatever the server says about it.
///
/// Library lists leave out the stream details that say whether a file is HDR, so until those are
/// loaded the file's name and its library's name have to do.
public struct Quality: Codable, Hashable, Sendable {
    public enum Range: Int, Codable, Sendable { case standard, hdr, dolbyVision }

    /// 2160 for 4K and so on. 0 when unknown.
    public var lines = 0
    public var range = Range.standard
    /// 4K with ten-bit colour is nearly always HDR. Good enough to rank by, not to put on a label.
    public var isLikelyHDR = false
    public var isRemux = false
    public var kbps = 0

    public init(lines: Int = 0, range: Range = .standard, isRemux: Bool = false, kbps: Int = 0) {
        self.lines = lines; self.range = range; self.isRemux = isRemux; self.kbps = kbps
        isLikelyHDR = range != .standard
    }

    public init(_ version: MediaVersion, library: String? = nil) {
        let part = version.parts.first
        lines = Self.lines(version)
        kbps = version.bitrate ?? 0
        let name = Words(part?.file.map { $0.split(whereSeparator: { "/\\".contains($0) }).last.map(String.init) ?? $0 } ?? "")
        let shelf = Words(library ?? "")
        isRemux = name.isRemux || (shelf.isRemux && lines >= 1080)
        if let video = part?.streams(.video).first {
            range = video.doviPresent ? .dolbyVision : video.isHDR ? .hdr : .standard
            isLikelyHDR = range != .standard
        } else {
            if lines >= 1080 { range = max(name.range, lines >= 2160 ? shelf.range : .standard) }
            isLikelyHDR = range != .standard || (lines >= 2160 && version.videoProfile?.lowercased().contains("10") == true)
        }
    }

    private static func lines(_ v: MediaVersion) -> Int {
        switch v.videoResolution?.lowercased() {
        case "8k": return 4320
        case "4k": return 2160
        case "sd": return 480
        case let r?: if let n = Int(r), n > 0 { return n }
        default: break
        }
        // Films are cropped, so width says more than height.
        guard let width = v.width else { return 0 }
        return width >= 7000 ? 4320 : width >= 3200 ? 2160 : width >= 1700 ? 1080 : width >= 1200 ? 720 : 480
    }

    private struct Words {
        var range = Range.standard
        var isRemux = false
        init(_ text: String) {
            let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }
            for (i, word) in words.enumerated() {
                switch word {
                case "dv", "dovi", "dolbyvision": range = .dolbyVision
                case "vision" where i > 0 && words[i - 1] == "dolby": range = .dolbyVision
                case "hdr", "hdr10", "hdr10plus", "hdr10p", "hlg": range = max(range, .hdr)
                case "remux", "bdremux": isRemux = true
                default: break
                }
            }
        }
    }

    public var resolutionLabel: String? {
        switch lines {
        case 4320...: "8K"
        case 2160...: "4K"
        case 720...: "\(lines)p"
        case 1...: "SD"
        default: nil
        }
    }

    public var rangeLabel: String? { [.hdr: "HDR", .dolbyVision: "Dolby Vision"][range] }

    /// "4K Dolby Vision", "1080p"
    public var label: String? { resolutionLabel.map { [$0, rangeLabel].compactMap { $0 }.joined(separator: " ") } }

    /// Resolution, then HDR over standard, then bitrate, then Dolby Vision.
    private var rank: (Int, Int, Int, Int) { (lines, isLikelyHDR ? 1 : 0, kbps, range.rawValue) }
    public static func isBetter(_ a: Quality, than b: Quality) -> Bool { a.rank > b.rank }
}

extension Quality.Range: Comparable {
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// Which copy of a title to play when there are several.
public enum VersionPreference: String, CaseIterable, Codable, Sendable, Identifiable {
    case best, hd, smallest
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .best: "Highest quality"
        case .hd: "1080p when there is one"
        case .smallest: "Smallest file"
        }
    }

    public func prefers(_ a: Quality, over b: Quality) -> Bool {
        switch self {
        case .best: return Quality.isBetter(a, than: b)
        case .hd:
            // Up to 1080p, better is better. Beyond it, the least overshoot wins.
            if (a.lines <= 1080) != (b.lines <= 1080) { return a.lines <= 1080 }
            return a.lines <= 1080 ? Quality.isBetter(a, than: b) : Quality.isBetter(b, than: a)
        case .smallest:
            if (a.kbps == 0) != (b.kbps == 0) { return a.kbps != 0 }
            return a.kbps < b.kbps
        }
    }

    /// Most wanted first. Equals keep their order.
    public func sort<T>(_ items: [T], by quality: (T) -> Quality) -> [T] {
        items.enumerated().map { ($0.offset, $0.element, quality($0.element)) }
            .sorted { a, b in prefers(a.2, over: b.2) || (!prefers(b.2, over: a.2) && a.0 < b.0) }.map(\.1)
    }
}

/// One playable file of a title: which library item it belongs to, and which of that item's versions it is.
public struct Copy: Identifiable, Hashable, Sendable {
    public var item: MediaItem
    public var version: Int
    public var library: String?
    public var quality: Quality

    public init(item: MediaItem, version: Int, library: String?) {
        self.item = item; self.version = version; self.library = library
        quality = Quality(item.versions[version], library: library)
    }

    public var media: MediaVersion { item.versions[version] }
    public var id: String { "\(item.ratingKey)-\(media.id)-\(version)" }

    /// "4K Dolby Vision, Extended Cut"
    public var name: String { [quality.label ?? media.summary, item.editionTitle ?? media.title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ") }

    /// "Remux · 71 Mbps · 62 GB · Movies - 4K Remux"
    public var detail: String {
        [quality.isRemux ? "Remux" : nil, quality.kbps > 0 ? "\((Double(quality.kbps) / 1000).formatted(.number.precision(.fractionLength(quality.kbps < 10_000 ? 1 : 0)))) Mbps" : nil,
         media.parts.first?.size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }, library].compactMap { $0 }.joined(separator: " · ")
    }
}

extension MediaItem {
    /// The same for every copy of a film, series, season or episode, whichever library it's in.
    public var titleKey: String? {
        guard [.movie, .show, .season, .episode].contains(kind) else { return nil }
        // Unmatched items carry local:// ids that only mean something to themselves.
        if let guid, guid.hasPrefix("plex://") { return guid }
        return guids.first { $0.id.hasPrefix("imdb://") }?.id
    }
}

extension Hub {
    /// Servers send one "Recently Added" row per library. With several libraries of the same films
    /// that's the same row over and over, so they become one.
    public static func merged(_ hubs: [Hub], unique: ([MediaItem]) -> [MediaItem]) -> [Hub] {
        var result: [Hub] = [], places: [String: Int] = [:]
        for var hub in hubs {
            let id = hub.identifier.lowercased()
            let isRecent = id.contains("recentlyadded") || (id.hasPrefix("home.") && id.hasSuffix(".recent"))
            guard isRecent, let kind = hub.items.first?.kind else { hub.items = unique(hub.items); result.append(hub); continue }
            let place = kind == .movie ? "films" : "series"
            if let i = places[place] {
                result[i].items += hub.items
                result[i].keys += hub.keys
            } else {
                places[place] = result.count
                hub.title = "Recently added \(place)"
                result.append(hub)
            }
        }
        for i in places.values {
            result[i].items = Array(unique(result[i].items.sorted { ($0.addedAt ?? 0) > ($1.addedAt ?? 0) }).prefix(30))
        }
        return result.filter { !$0.items.isEmpty }
    }
}

extension PlexServer {
    /// Everything in any library that is this same title.
    public func sameTitle(_ guid: String, kind: MediaKind) async throws -> [MediaItem] {
        try await container("/library/all", [("type", Self.typeNumber(kind)), ("guid", guid)]).items
    }

    /// Full details for several items in one request.
    public func items(_ ratingKeys: [String]) async throws -> [MediaItem] {
        guard !ratingKeys.isEmpty else { return [] }
        let found = try await container("/library/metadata/\(ratingKeys.joined(separator: ","))", Self.detail).items
        return ratingKeys.compactMap { key in found.first { $0.ratingKey == key } }
    }
}

extension MediaItem {
    /// Slimmed down for the index: file details become a `quality`.
    public func indexed(library: String?) -> MediaItem {
        var item = self
        item.quality = versions.map { Quality($0, library: library) }.max { Quality.isBetter($1, than: $0) }
        item.versions = []
        return item
    }
}
