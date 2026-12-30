import Foundation

// MARK: - Lenient decoding
// Plex is inconsistent about whether numbers and flags arrive as strings, so every
// scalar goes through these.

extension KeyedDecodingContainer {
    func string(_ key: Key) -> String? {
        if let v = try? decodeIfPresent(String.self, forKey: key) { return v }
        if let v = try? decodeIfPresent(Int.self, forKey: key) { return String(v) }
        if let v = try? decodeIfPresent(Double.self, forKey: key) { return String(v) }
        return nil
    }

    func int(_ key: Key) -> Int? {
        if let v = try? decodeIfPresent(Int.self, forKey: key) { return v }
        if let v = try? decodeIfPresent(Double.self, forKey: key) { return Int(exactly: v.rounded(.towardZero)) }
        if let v = try? decodeIfPresent(String.self, forKey: key) { return Int(v) ?? Double(v).flatMap { Int(exactly: $0.rounded(.towardZero)) } }
        return nil
    }

    func double(_ key: Key) -> Double? {
        if let v = try? decodeIfPresent(Double.self, forKey: key) { return v }
        if let v = try? decodeIfPresent(String.self, forKey: key) { return Double(v) }
        return nil
    }

    func bool(_ key: Key) -> Bool { flag(key) ?? false }

    /// An absent stream property is unknown. In particular, older indexes
    /// did not preserve Dolby Vision layer information.
    func flag(_ key: Key) -> Bool? {
        if let v = try? decodeIfPresent(Bool.self, forKey: key) { return v }
        if let v = try? decodeIfPresent(Int.self, forKey: key) { return v != 0 }
        if let v = try? decodeIfPresent(String.self, forKey: key) {
            switch v.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true", "yes": return true
            case "0", "false", "no": return false
            default: break
            }
        }
        return nil
    }

    /// Arrays drop elements that fail to decode instead of failing the whole response.
    func list<T: Decodable>(_ key: Key) -> [T] {
        guard let boxes = try? decodeIfPresent([Lossy<T>].self, forKey: key) else { return [] }
        return boxes.compactMap(\.value)
    }
}

private struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

// MARK: - Library items

public enum MediaKind: String, Codable, Sendable, CaseIterable {
    case movie, show, season, episode, clip, collection, playlist, person, artist, album, track, photo, unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MediaKind(rawValue: raw) ?? .unknown
    }

    /// Kinds Foyer knows how to show.
    public var isVideo: Bool {
        switch self {
        case .movie, .show, .season, .episode, .clip, .collection, .playlist: true
        default: false
        }
    }
}

public struct Tag: Codable, Hashable, Sendable, Identifiable {
    public var tag: String
    public var tagID: String?
    public var role: String?
    public var thumb: String?
    public var filter: String?
    public var id: String { "\(tagID ?? tag)-\(role ?? "")" }

    enum CodingKeys: String, CodingKey { case tag, role, thumb, filter, tagID = "id" }

    public init(tag: String, role: String? = nil, thumb: String? = nil) {
        self.tag = tag; self.role = role; self.thumb = thumb
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tag = c.string(.tag) ?? ""
        tagID = c.string(.tagID)
        role = c.string(.role)
        thumb = c.string(.thumb)
        filter = c.string(.filter)
    }
}

public struct ExternalID: Codable, Hashable, Sendable {
    public var id: String
    public init(id: String) { self.id = id }
}

public struct ArtImage: Codable, Hashable, Sendable {
    public var type: String
    public var url: String
}

public struct UltraBlurColors: Codable, Hashable, Sendable {
    public var topLeft: String
    public var topRight: String
    public var bottomRight: String
    public var bottomLeft: String

    public init(topLeft: String, topRight: String, bottomRight: String, bottomLeft: String) {
        self.topLeft = topLeft; self.topRight = topRight; self.bottomRight = bottomRight; self.bottomLeft = bottomLeft
    }
}

public struct MediaStream: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: Int, Codable, Sendable { case video = 1, audio, subtitle, lyrics }

    public var id: Int
    public var kind: Kind
    public var index: Int?
    public var codec: String?
    public var key: String?
    public var language: String?
    public var languageTag: String?
    public var title: String?
    public var displayTitle: String?
    public var extendedDisplayTitle: String?
    public var channels: Int?
    public var width: Int?
    public var height: Int?
    public var bitrate: Int?
    public var frameRate: Double?
    public var profile: String?
    public var bitDepth: Int?
    public var chromaSubsampling: String?
    public var colorPrimaries: String?
    public var colorSpace: String?
    public var colorTrc: String?
    public var doviPresent: Bool
    public var doviProfile: Int?
    public var doviBLPresent: Bool?
    public var doviELPresent: Bool?
    public var doviRPUPresent: Bool?
    public var selected: Bool
    public var forced: Bool

    /// A track discovered at playback time when the catalogue carries no track list.
    public init(id: Int, kind: Kind, label: String, codec: String?, selected: Bool) {
        self.id = id; self.kind = kind; self.displayTitle = label
        self.codec = codec; self.selected = selected
        doviPresent = false; forced = false
    }

    enum CodingKeys: String, CodingKey {
        case id, index, codec, key, language, languageTag, title, displayTitle, extendedDisplayTitle
        case channels, width, height, bitrate, frameRate, colorTrc, selected, forced
        case profile, bitDepth, chromaSubsampling, colorPrimaries, colorSpace
        case kind = "streamType", doviPresent = "DOVIPresent"
        case doviProfile = "DOVIProfile", doviBLPresent = "DOVIBLPresent"
        case doviELPresent = "DOVIELPresent", doviRPUPresent = "DOVIRPUPresent"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.int(.id) ?? 0
        kind = Kind(rawValue: c.int(.kind) ?? 0) ?? .lyrics
        index = c.int(.index)
        codec = c.string(.codec)
        key = c.string(.key)
        language = c.string(.language)
        languageTag = c.string(.languageTag)
        title = c.string(.title)
        displayTitle = c.string(.displayTitle)
        extendedDisplayTitle = c.string(.extendedDisplayTitle)
        channels = c.int(.channels)
        width = c.int(.width)
        height = c.int(.height)
        bitrate = c.int(.bitrate)
        frameRate = c.double(.frameRate)
        profile = c.string(.profile)
        bitDepth = c.int(.bitDepth)
        chromaSubsampling = c.string(.chromaSubsampling)
        colorPrimaries = c.string(.colorPrimaries)
        colorSpace = c.string(.colorSpace)
        colorTrc = c.string(.colorTrc)
        doviProfile = c.int(.doviProfile).flatMap { $0 > 0 ? $0 : nil }
        doviBLPresent = c.flag(.doviBLPresent)
        doviELPresent = c.flag(.doviELPresent)
        doviRPUPresent = c.flag(.doviRPUPresent)
        doviPresent = c.bool(.doviPresent) || doviProfile != nil || doviRPUPresent == true || doviELPresent == true
        selected = c.bool(.selected)
        forced = c.bool(.forced)
    }

    public var isHDR: Bool { doviPresent || hdrTransferLabel != nil }

    var hdrTransferLabel: String? {
        switch colorTrc?.lowercased() {
        case "smpte2084", "smpte-st-2084", "pq", "16": "HDR10"
        case "arib-std-b67", "hlg", "18": "HLG"
        default: nil
        }
    }

    /// Bitmap subtitles can't be restyled or sent as text.
    public var isImageSubtitle: Bool {
        guard kind == .subtitle, let codec else { return false }
        return ["pgs", "vobsub", "dvd_subtitle", "hdmv_pgs_subtitle", "dvb_subtitle", "sub"].contains(codec.lowercased())
    }
    public var label: String { extendedDisplayTitle ?? displayTitle ?? title ?? language ?? "Unknown" }
}

public struct MediaPart: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var key: String
    public var duration: Int?
    public var file: String?
    public var size: Int?
    public var container: String?
    public var indexes: String?
    public var streams: [MediaStream]

    enum CodingKeys: String, CodingKey { case id, key, duration, file, size, container, indexes, streams = "Stream" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.int(.id) ?? 0
        key = c.string(.key) ?? ""
        duration = c.int(.duration)
        file = c.string(.file)
        size = c.int(.size)
        container = c.string(.container)
        indexes = c.string(.indexes)
        streams = c.list(.streams)
    }

    init(id: Int, key: String) {
        self.id = id; self.key = key; streams = []
    }

    public func streams(_ kind: MediaStream.Kind) -> [MediaStream] { streams.filter { $0.kind == kind } }
    public var hasScrubThumbnails: Bool { indexes?.isEmpty == false }
}

public struct MediaVersion: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var duration: Int?
    public var bitrate: Int?
    public var width: Int?
    public var height: Int?
    public var videoResolution: String?
    public var videoCodec: String?
    public var videoProfile: String?
    public var audioCodec: String?
    public var audioChannels: Int?
    public var container: String?
    public var title: String?
    public var parts: [MediaPart]

    enum CodingKeys: String, CodingKey {
        case id, duration, bitrate, width, height, videoResolution, videoCodec, videoProfile, audioCodec, audioChannels, container, title
        case parts = "Part"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.int(.id) ?? 0
        duration = c.int(.duration)
        bitrate = c.int(.bitrate)
        width = c.int(.width)
        height = c.int(.height)
        videoResolution = c.string(.videoResolution)
        videoCodec = c.string(.videoCodec)
        videoProfile = c.string(.videoProfile)
        audioCodec = c.string(.audioCodec)
        audioChannels = c.int(.audioChannels)
        container = c.string(.container)
        title = c.string(.title)
        parts = c.list(.parts)
    }

    init(id: Int, part: MediaPart, height: Int?, codec: String?) {
        self.id = id; parts = [part]; self.height = height; videoCodec = codec
        videoResolution = height.map { $0 >= 2160 ? "4k" : String($0) }
    }

    public var resolutionLabel: String? {
        guard let r = videoResolution?.lowercased(), !r.isEmpty else { return nil }
        if r == "4k" { return "4K" }
        if r == "8k" { return "8K" }
        return r == "sd" ? "SD" : "\(r)p"
    }

    public var channelLabel: String? {
        switch audioChannels {
        case .some(8): "7.1"
        case .some(7): "6.1"
        case .some(6): "5.1"
        case .some(2): "Stereo"
        case .some(1): "Mono"
        default: nil
        }
    }

    public var dynamicRangeLabel: String? {
        guard let video = parts.first?.streams(.video).first else { return nil }
        if video.doviPresent { return "Dolby Vision" }
        return video.isHDR ? "HDR" : nil
    }

    /// "4K · HDR · HEVC · TrueHD 7.1"
    public var summary: String {
        let audio = [audioCodec.map(Self.codecLabel), channelLabel].compactMap { $0 }.joined(separator: " ")
        return [resolutionLabel, dynamicRangeLabel, videoCodec.map(Self.codecLabel), audio.isEmpty ? nil : audio]
            .compactMap { $0 }.joined(separator: " · ")
    }

    static func codecLabel(_ codec: String) -> String {
        switch codec.lowercased() {
        case "hevc", "h265": "HEVC"
        case "h264": "H.264"
        case "av1": "AV1"
        case "truehd": "TrueHD"
        case "dca", "dts": "DTS"
        case "dca-ma": "DTS-HD MA"
        case "eac3": "Dolby Digital+"
        case "ac3": "Dolby Digital"
        case "aac": "AAC"
        case "flac": "FLAC"
        case "opus": "Opus"
        default: codec.uppercased()
        }
    }
}

public struct Chapter: Codable, Hashable, Sendable, Identifiable {
    public var index: Int
    public var title: String?
    public var start: Int
    public var end: Int
    public var thumb: String?
    public var id: Int { start }

    enum CodingKeys: String, CodingKey { case index, thumb, title = "tag", start = "startTimeOffset", end = "endTimeOffset" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = c.int(.index) ?? 0
        title = c.string(.title)
        start = c.int(.start) ?? 0
        end = c.int(.end) ?? 0
        thumb = c.string(.thumb)
    }
}

public struct Marker: Codable, Hashable, Sendable {
    public enum Kind: String, Sendable { case intro, credits, commercial }
    public var type: String
    public var start: Int
    public var end: Int
    public var isFinal: Bool
    public var kind: Kind? { Kind(rawValue: type) }

    enum CodingKeys: String, CodingKey { case type, start = "startTimeOffset", end = "endTimeOffset", isFinal = "final" }

    public init(type: String, start: Int, end: Int, isFinal: Bool = false) {
        self.type = type; self.start = start; self.end = end; self.isFinal = isFinal
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = c.string(.type) ?? ""
        start = c.int(.start) ?? 0
        end = c.int(.end) ?? 0
        isFinal = c.bool(.isFinal)
    }
}

public struct ItemList: Codable, Hashable, Sendable {
    public var items: [MediaItem]
    init(items: [MediaItem]) { self.items = items }
    enum CodingKeys: String, CodingKey { case items = "Metadata" }
    public init(from decoder: Decoder) throws {
        items = try decoder.container(keyedBy: CodingKeys.self).list(.items)
    }
}

public struct MediaItem: Codable, Hashable, Sendable, Identifiable {
    public var ratingKey: String
    public var key: String
    public var guid: String?
    public var kind: MediaKind
    public var subtype: String?
    public var title: String
    public var originalTitle: String?
    public var editionTitle: String?
    public var tagline: String?
    public var summary: String?
    public var studio: String?
    public var year: Int?
    public var contentRating: String?
    public var rating: Double?
    public var audienceRating: Double?
    public var ratingImage: String?
    public var originallyAvailableAt: String?
    public var addedAt: Int?
    public var lastViewedAt: Int?
    public var duration: Int?
    public var viewOffset: Int?
    public var viewCount: Int?
    public var index: Int?
    public var parentIndex: Int?
    public var leafCount: Int?
    public var viewedLeafCount: Int?
    public var childCount: Int?
    public var thumb: String?
    public var art: String?
    public var composite: String?
    public var parentThumb: String?
    public var grandparentThumb: String?
    public var grandparentArt: String?
    public var parentTitle: String?
    public var grandparentTitle: String?
    public var parentRatingKey: String?
    public var grandparentRatingKey: String?
    public var librarySectionID: String?
    public var playlistItemID: Int?
    public var playlistType: String?
    public var guids: [ExternalID]
    /// Set by providers that already have the series metadata when building an episode.
    public var seriesGuids: [ExternalID]?
    public var genres: [Tag]
    public var directors: [Tag]
    public var writers: [Tag]
    public var roles: [Tag]
    public var versions: [MediaVersion]
    public var chapters: [Chapter]
    public var markers: [Marker]
    public var images: [ArtImage]
    public var colors: UltraBlurColors?
    public var extras: ItemList?
    public var onDeck: ItemList?
    /// Worked out by Foyer when it indexes the library. Never sent by the server.
    public var quality: Quality?

    public var id: String { playlistItemID.map { "\(ratingKey)#\($0)" } ?? ratingKey }

    enum CodingKeys: String, CodingKey {
        case ratingKey, key, guid, subtype, title, originalTitle, editionTitle, tagline, summary, studio, year, contentRating
        case rating, audienceRating, ratingImage, originallyAvailableAt, addedAt, lastViewedAt, duration, viewOffset, viewCount
        case index, parentIndex, leafCount, viewedLeafCount, childCount, thumb, art, composite, parentThumb, grandparentThumb
        case grandparentArt, parentTitle, grandparentTitle, parentRatingKey, grandparentRatingKey, librarySectionID
        case playlistItemID, playlistType
        case kind = "type", guids = "Guid", genres = "Genre", directors = "Director", writers = "Writer", roles = "Role"
        case versions = "Media", chapters = "Chapter", markers = "Marker", images = "Image", colors = "UltraBlurColors"
        case extras = "Extras", onDeck = "OnDeck", quality = "foyerQuality"
    }

    public init(ratingKey: String, kind: MediaKind, title: String, year: Int? = nil, studio: String? = nil, guids: [ExternalID] = []) {
        self.ratingKey = ratingKey
        self.key = "/library/metadata/\(ratingKey)"
        self.kind = kind
        self.title = title
        self.year = year
        self.studio = studio
        self.guids = guids
        genres = []; directors = []; writers = []; roles = []; versions = []; chapters = []; markers = []; images = []
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c.decodeIfPresent(MediaKind.self, forKey: .kind)) ?? .unknown
        key = c.string(.key) ?? ""
        // An item we can't address can't be opened or played, so treat it as undecodable.
        guard let rk = c.string(.ratingKey) else {
            throw DecodingError.dataCorruptedError(forKey: .ratingKey, in: c, debugDescription: "missing ratingKey")
        }
        ratingKey = rk
        title = c.string(.title) ?? ""
        guid = c.string(.guid)
        subtype = c.string(.subtype)
        originalTitle = c.string(.originalTitle)
        editionTitle = c.string(.editionTitle)
        tagline = c.string(.tagline)
        summary = c.string(.summary)
        studio = c.string(.studio)
        year = c.int(.year)
        contentRating = c.string(.contentRating)
        rating = c.double(.rating)
        audienceRating = c.double(.audienceRating)
        ratingImage = c.string(.ratingImage)
        originallyAvailableAt = c.string(.originallyAvailableAt)
        addedAt = c.int(.addedAt)
        lastViewedAt = c.int(.lastViewedAt)
        duration = c.int(.duration)
        viewOffset = c.int(.viewOffset)
        viewCount = c.int(.viewCount)
        index = c.int(.index)
        parentIndex = c.int(.parentIndex)
        leafCount = c.int(.leafCount)
        viewedLeafCount = c.int(.viewedLeafCount)
        childCount = c.int(.childCount)
        thumb = c.string(.thumb)
        art = c.string(.art)
        composite = c.string(.composite)
        parentThumb = c.string(.parentThumb)
        grandparentThumb = c.string(.grandparentThumb)
        grandparentArt = c.string(.grandparentArt)
        parentTitle = c.string(.parentTitle)
        grandparentTitle = c.string(.grandparentTitle)
        parentRatingKey = c.string(.parentRatingKey)
        grandparentRatingKey = c.string(.grandparentRatingKey)
        librarySectionID = c.string(.librarySectionID)
        playlistItemID = c.int(.playlistItemID)
        playlistType = c.string(.playlistType)
        guids = c.list(.guids)
        genres = c.list(.genres)
        directors = c.list(.directors)
        writers = c.list(.writers)
        roles = c.list(.roles)
        versions = c.list(.versions)
        chapters = c.list(.chapters)
        markers = c.list(.markers)
        images = c.list(.images)
        colors = try? c.decodeIfPresent(UltraBlurColors.self, forKey: .colors)
        extras = try? c.decodeIfPresent(ItemList.self, forKey: .extras)
        onDeck = try? c.decodeIfPresent(ItemList.self, forKey: .onDeck)
        quality = try? c.decodeIfPresent(Quality.self, forKey: .quality)
    }
}

extension MediaItem {
    public var isWatched: Bool {
        switch kind {
        case .show, .season: (leafCount ?? 0) > 0 && viewedLeafCount == leafCount
        default: (viewCount ?? 0) > 0 && (viewOffset ?? 0) == 0
        }
    }

    public var unwatchedCount: Int? {
        guard kind == .show || kind == .season, let leafCount else { return nil }
        let left = leafCount - (viewedLeafCount ?? 0)
        return left > 0 ? left : nil
    }

    /// 0...1 while partly watched.
    public var progress: Double? {
        guard let viewOffset, let duration, duration > 0, viewOffset > 0 else { return nil }
        return min(1, Double(viewOffset) / Double(duration))
    }

    public var isPlayable: Bool { kind == .movie || kind == .episode || kind == .clip }

    public func image(_ type: String) -> String? { images.first { $0.type == type }?.url }
    public var clearLogo: String? { image("clearLogo") }

    /// Portrait artwork: episodes use their show's poster.
    public var poster: String? {
        switch kind {
        case .episode: grandparentThumb ?? parentThumb ?? thumb
        case .playlist, .collection: thumb ?? composite
        default: thumb ?? parentThumb
        }
    }

    /// Landscape artwork.
    public var still: String? { kind == .episode || kind == .clip ? (thumb ?? grandparentArt ?? art) : (art ?? thumb) }
    public var backdrop: String? { art ?? grandparentArt ?? thumb }

    /// Title of the thing on the poster (the show, for an episode).
    public var displayTitle: String { kind == .episode ? (grandparentTitle ?? title) : title }

    public var episodeCode: String? {
        guard kind == .episode, let index else { return nil }
        guard let parentIndex else { return "E\(index)" }
        return "S\(parentIndex) E\(index)"
    }

    public var displaySubtitle: String {
        switch kind {
        case .episode: [episodeCode, title].compactMap { $0 }.joined(separator: " · ")
        case .season: leafCount.map { "\($0) episode\($0 == 1 ? "" : "s")" } ?? ""
        case .show: childCount.map { "\($0) season\($0 == 1 ? "" : "s")" } ?? year.map(String.init) ?? ""
        case .collection, .playlist: (childCount ?? leafCount).map { "\($0) item\($0 == 1 ? "" : "s")" } ?? ""
        default: year.map(String.init) ?? ""
        }
    }

    public var runtimeLabel: String? {
        guard let duration, duration > 0 else { return nil }
        let minutes = Int((Double(duration) / 60_000).rounded())
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(max(1, minutes))m"
    }

    public var remainingLabel: String? {
        guard let duration, let viewOffset, viewOffset > 0 else { return nil }
        let minutes = max(1, (duration - viewOffset) / 60_000)
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m left" : "\(minutes)m left"
    }

    /// Critic score when present, otherwise audience. Plex uses a 0–10 scale.
    public var score: Double? { rating ?? audienceRating }
}

// MARK: - Containers

public struct Hub: Decodable, Hashable, Sendable, Identifiable {
    public var identifier: String
    public var title: String
    public var type: String?
    public var key: String?
    public var hubKey: String?
    public var more: Bool
    public var size: Int
    public var items: [MediaItem]
    public var tags: [Tag]
    /// Where "see all" leads. More than one when rows have been merged.
    public var keys: [String]
    public var id: String { identifier }

    init(id: String, title: String, items: [MediaItem]) {
        identifier = id; self.title = title; self.items = items
        more = false; size = items.count; keys = []; tags = []
    }

    enum CodingKeys: String, CodingKey {
        case title, type, key, hubKey, more, size, identifier = "hubIdentifier", items = "Metadata", tags = "Directory"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = c.string(.title) ?? ""
        type = c.string(.type)
        key = c.string(.key)
        hubKey = c.string(.hubKey)
        identifier = c.string(.identifier) ?? key ?? title
        more = c.bool(.more)
        size = c.int(.size) ?? 0
        items = c.list(.items)
        tags = c.list(.tags)
        keys = key.map { [$0] } ?? []
    }
}

public struct LibrarySection: Codable, Hashable, Sendable, Identifiable {
    public var key: String
    public var title: String
    public var type: String
    public var uuid: String?
    public var updatedAt: Int?
    public var contentChangedAt: Int?
    public var id: String { key }
    public var isVideo: Bool { type == "movie" || type == "show" }
    public var kind: MediaKind { type == "show" ? .show : .movie }

    init(key: String, title: String, kind: MediaKind) {
        self.key = key; self.title = title; type = kind.rawValue; uuid = key
    }

    enum CodingKeys: String, CodingKey { case key, title, type, uuid, updatedAt, contentChangedAt }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = c.string(.key) ?? ""
        title = c.string(.title) ?? ""
        type = c.string(.type) ?? ""
        uuid = c.string(.uuid)
        updatedAt = c.int(.updatedAt)
        contentChangedAt = c.int(.contentChangedAt)
    }
}

/// A selectable value inside a filter, such as one genre.
public struct FilterValue: Decodable, Hashable, Sendable, Identifiable {
    public var key: String
    public var title: String
    public var id: String { key }
    enum CodingKeys: String, CodingKey { case key, title }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = c.string(.key) ?? ""
        title = c.string(.title) ?? ""
    }
}

struct MediaContainer: Decodable, Sendable {
    var size: Int
    var totalSize: Int?
    var machineIdentifier: String?
    var friendlyName: String?
    var version: String?
    var items: [MediaItem]
    var hubs: [Hub]
    var sections: [LibrarySection]
    var values: [FilterValue]
    var directDecisionCode: Int?
    var generalDecisionCode: Int?
    var generalDecisionText: String?
    var transcodeDecisionCode: Int?
    var transcodeDecisionText: String?

    struct Envelope: Decodable { var MediaContainer: FoyerKit.MediaContainer }

    enum CodingKeys: String, CodingKey {
        case size, totalSize, machineIdentifier, friendlyName, version, items = "Metadata", hubs = "Hub", directory = "Directory"
        case directDecisionCode = "directPlayDecisionCode", generalDecisionCode, generalDecisionText
        case transcodeDecisionCode, transcodeDecisionText
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        size = c.int(.size) ?? 0
        totalSize = c.int(.totalSize)
        machineIdentifier = c.string(.machineIdentifier)
        friendlyName = c.string(.friendlyName)
        version = c.string(.version)
        items = c.list(.items)
        hubs = c.list(.hubs)
        sections = c.list(.directory)
        values = c.list(.directory)
        directDecisionCode = c.int(.directDecisionCode)
        generalDecisionCode = c.int(.generalDecisionCode)
        generalDecisionText = c.string(.generalDecisionText)
        transcodeDecisionCode = c.int(.transcodeDecisionCode)
        transcodeDecisionText = c.string(.transcodeDecisionText)
    }
}
