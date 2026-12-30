import Foundation

public enum ChannelSource: Codable, Hashable, Sendable {
    case list(url: String)
    case studio(names: [String])
    case tmdb(provider: Int)
    /// Only the list's id: the address and key live in settings, so a shared channel pack
    /// can't point the user's Radarr key at somebody else's server.
    case radarr(listID: Int, name: String)
    case collection(ratingKey: String, title: String)
    case file(name: String, entries: [ListEntry])

    enum CodingKeys: String, CodingKey { case type, url, names, provider, listID, name, ratingKey, title, entries }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "list": self = .list(url: try c.decode(String.self, forKey: .url))
        case "studio": self = .studio(names: try c.decode([String].self, forKey: .names))
        case "tmdb": self = .tmdb(provider: try c.decode(Int.self, forKey: .provider))
        case "radarr": self = .radarr(listID: try c.decode(Int.self, forKey: .listID), name: c.string(.name) ?? "Radarr list")
        case "collection": self = .collection(ratingKey: try c.decode(String.self, forKey: .ratingKey), title: c.string(.title) ?? "Collection")
        case "file": self = .file(name: c.string(.name) ?? "Imported file", entries: try c.decode([ListEntry].self, forKey: .entries))
        case let other: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "unknown source \(other)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .list(let url): try c.encode("list", forKey: .type); try c.encode(url, forKey: .url)
        case .studio(let names): try c.encode("studio", forKey: .type); try c.encode(names, forKey: .names)
        case .tmdb(let provider): try c.encode("tmdb", forKey: .type); try c.encode(provider, forKey: .provider)
        case .radarr(let id, let name):
            try c.encode("radarr", forKey: .type)
            try c.encode(id, forKey: .listID); try c.encode(name, forKey: .name)
        case .collection(let key, let title):
            try c.encode("collection", forKey: .type); try c.encode(key, forKey: .ratingKey); try c.encode(title, forKey: .title)
        case .file(let name, let entries):
            try c.encode("file", forKey: .type); try c.encode(name, forKey: .name); try c.encode(entries, forKey: .entries)
        }
    }

    public var label: String {
        switch self {
        case .list(let url): ListLocation(url)?.name ?? url
        case .studio(let names): names.count > 2 ? "\(names.prefix(2).joined(separator: ", ")) and \(names.count - 2) more studios" : names.joined(separator: ", ")
        case .tmdb: "Streaming catalogue from TMDB"
        case .radarr(_, let name): name
        case .collection(_, let title): title
        case .file(let name, _): name
        }
    }
}

/// What plays when a channel is opened.
public enum Opening: String, Codable, Sendable, CaseIterable, Identifiable {
    case glow, curtain, stardust, iris, current, eclipse, bounce, leader, watercolour, rolling, rising
    /// The viewer's own video file. It stays on this Mac; packs only say that there is one.
    case clip
    case none

    /// Packs from newer versions may name openings this one doesn't have.
    public init(from decoder: Decoder) throws { self = Opening(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .glow }

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .leader: "Film leader"
        case .rolling: "Rolling letters"
        case .clip: "Your own clip"
        default: rawValue.capitalized
        }
    }
    /// Seconds before the page starts to show.
    public var duration: Double {
        switch self {
        case .none: 0
        case .glow: 1.3
        case .bounce, .rising: 1.9
        case .iris, .rolling: 2.1
        case .leader: 2.3
        default: 2.2
        }
    }
}

public struct Channel: Codable, Hashable, Sendable, Identifiable {
    public enum Style: String, Codable, Sendable, CaseIterable { case condensed, wide, rounded }
    public struct Shelf: Codable, Hashable, Sendable { public var title: String; public var studios: [String] }

    public var id: String
    public var name: String
    public var wordmark: String
    public var style: Style
    public var accent: String
    public var ink: String
    public var blurb: String
    public var sources: [ChannelSource]
    public var shelves: [Shelf]
    /// Missing in channels saved before openings existed; `playedOpening` fills it in.
    public var opening: Opening?
    public var playedOpening: Opening { opening ?? ChannelPack.presets.first { $0.id == id }?.opening ?? .glow }

    public init(id: String = UUID().uuidString.lowercased(), name: String, wordmark: String? = nil, style: Style = .condensed,
                accent: String = "#8AB4FF", ink: String = "#080B12", blurb: String = "", sources: [ChannelSource] = [], shelves: [Shelf] = [], opening: Opening? = nil) {
        self.id = id; self.name = name; self.wordmark = wordmark ?? name; self.style = style
        self.accent = accent; self.ink = ink; self.blurb = blurb; self.sources = sources; self.shelves = shelves; self.opening = opening
    }
}

public struct ChannelPack: Codable, Sendable {
    public var version: Int
    public var channels: [Channel]
    public init(channels: [Channel]) { version = 1; self.channels = channels }

    /// Gives saved copies of built-in channels any lists the built-in version has and they don't.
    public static func addingPresetLists(to channels: [Channel]) -> [Channel] {
        channels.map { channel in
            guard let preset = presets.first(where: { $0.id == channel.id }) else { return channel }
            var channel = channel
            channel.sources += preset.sources.filter { if case .list = $0 { !channel.sources.contains($0) } else { false } }
            return channel
        }
    }

    public static let presets: [Channel] = {
        guard let url = Bundle.module.url(forResource: "channels", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let pack = try? JSONDecoder().decode(ChannelPack.self, from: data) else { return [] }
        return pack.channels
    }()
}

/// A channel after its sources have been matched against the library.
public struct ChannelContents: Codable, Sendable, Hashable {
    /// Matched titles, best-ranked first.
    public var ratingKeys: [String]
    /// Titles from ranked lists only, for the Top 10 row.
    public var ranked: [String]
    /// Listed titles the library doesn't have.
    public var missing: [ListEntry]
    public var errors: [String]
    public var updatedAt: Date

    public init(ratingKeys: [String] = [], ranked: [String] = [], missing: [ListEntry] = [], errors: [String] = [], updatedAt: Date = .now) {
        self.ratingKeys = ratingKeys; self.ranked = ranked; self.missing = missing; self.errors = errors; self.updatedAt = updatedAt
    }
}

public struct ChannelResolver: Sendable {
    public var fetcher: ListFetcher
    public var cache: ListCache?
    public var collection: @Sendable (String) async throws -> [MediaItem]

    public init(fetcher: ListFetcher, cache: ListCache? = nil, collection: @escaping @Sendable (String) async throws -> [MediaItem]) {
        self.fetcher = fetcher; self.cache = cache; self.collection = collection
    }

    private func cached(_ key: String, _ load: () async throws -> [ListEntry]) async throws -> [ListEntry] {
        guard let cache else { return try await load() }
        if let fresh = await cache.entries(key, maxAge: 6 * 3600) { return fresh }
        do {
            let entries = try await load()
            if !entries.isEmpty { await cache.store(entries, for: key) }
            return entries
        } catch {
            // An old copy beats an empty channel when a list site is down.
            if let stale = await cache.entries(key, maxAge: .infinity) { return stale }
            throw error
        }
    }

    public func resolve(_ channel: Channel, in index: LibraryIndex) async -> ChannelContents {
        enum Outcome: Sendable { case entries([ListEntry]), items([MediaItem]), failed(String) }
        let outcomes: [Outcome] = await withTaskGroup(of: (Int, Outcome).self) { group in
            for (i, source) in channel.sources.enumerated() {
                group.addTask {
                    do {
                        switch source {
                        case .studio(let names): return (i, .items(index.studios(names)))
                        case .file(_, let entries): return (i, .entries(entries))
                        case .collection(let key, _): return (i, .items(try await collection(key).compactMap { index[$0.ratingKey] }))
                        case .tmdb(let provider): return (i, .entries(try await cached("tmdb:\(provider):\(fetcher.credentials.region)") { try await fetcher.tmdbProvider(provider) }))
                        case .radarr(let id, _): return (i, .entries(try await cached("radarr:\(id)") { try await fetcher.radarrEntries(listID: id) }))
                        case .list(let url):
                            guard let location = ListLocation(url) else { return (i, .failed("“\(url)” isn't a web address.")) }
                            return (i, .entries(try await cached(location.fetchURL?.absoluteString ?? url) { try await fetcher.entries(for: location) }))
                        }
                    } catch { return (i, .failed(error.localizedDescription)) }
                }
            }
            var all = [(Int, Outcome)]()
            for await outcome in group { all.append(outcome) }
            return all.sorted { $0.0 < $1.0 }.map(\.1)
        }

        var contents = ChannelContents()
        var seen = Set<String>(), rankedSeen = Set<String>(), lists: [[MediaItem]] = [], rest: [MediaItem] = [], missing = Set<ListEntry>()
        for outcome in outcomes {
            switch outcome {
            case .entries(let entries):
                lists.append(index.match(entries))
                for entry in entries where index.indices(for: entry).isEmpty && missing.insert(entry).inserted { contents.missing.append(entry) }
            case .items(let items): rest += items
            case .failed(let why): contents.errors.append(why)
            }
        }
        // Interleave the lists so a film list doesn't bury the series list after it.
        for i in 0..<(lists.map(\.count).max() ?? 0) {
            for list in lists where i < list.count && rankedSeen.insert(list[i].ratingKey).inserted { contents.ranked.append(list[i].ratingKey) }
        }
        for key in contents.ranked + rest.map(\.ratingKey) where seen.insert(key).inserted { contents.ratingKeys.append(key) }
        return contents
    }
}

/// Fetched lists, kept on disk so channels open instantly and survive a list site being down.
public actor ListCache {
    private struct Record: Codable { var entries: [ListEntry]; var date: Date }
    private var records: [String: Record]
    private let file: URL

    public init(file: URL) {
        self.file = file
        records = (try? JSONDecoder().decode([String: Record].self, from: Data(contentsOf: file))) ?? [:]
    }

    func entries(_ key: String, maxAge: TimeInterval) -> [ListEntry]? {
        guard let record = records[key], Date.now.timeIntervalSince(record.date) < maxAge else { return nil }
        return record.entries
    }

    func store(_ entries: [ListEntry], for key: String) {
        records[key] = Record(entries: entries, date: .now)
        try? JSONEncoder().encode(records).write(to: file, options: .atomic)
    }

    /// Makes the next lookup go to the network while keeping old copies as a fallback.
    public func expire() {
        for key in records.keys { records[key]?.date = .distantPast }
    }
}
