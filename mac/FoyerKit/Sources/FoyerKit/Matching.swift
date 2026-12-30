import Foundation

/// Looks up library items by external id, title and studio.
///
/// Libraries often hold several copies of a title: 1080p here, 4K there. Given a preference, the index
/// lists each title once, and any copy's key leads to that one entry.
public struct LibraryIndex: Sendable {
    public let items: [MediaItem]
    /// Every copy, as the server lists them.
    public let source: [MediaItem]
    public let preference: VersionPreference?
    /// Copies of each title that has more than one, most wanted first, by `titleKey`.
    private var copiesByTitle: [String: [MediaItem]] = [:]
    private var byID: [String: [Int]] = [:]
    private var byTitle: [String: [Int]] = [:]
    private var byStudio: [String: [Int]] = [:]
    private var byKey: [String: Int] = [:]

    public init(_ source: [MediaItem] = [], merging preference: VersionPreference? = nil) {
        self.source = source
        self.preference = preference
        var copiesByTitle: [String: [MediaItem]] = [:]
        for (key, group) in Dictionary(grouping: source.filter { $0.titleKey != nil }, by: { $0.titleKey! }) where group.count > 1 {
            // Copies of a series can hold different episodes. The fullest one stands for them all.
            copiesByTitle[key] = group[0].kind == .show ? group.sorted { ($0.leafCount ?? 0, $1.ratingKey) > ($1.leafCount ?? 0, $0.ratingKey) }
                : (preference ?? .best).sort(group) { $0.quality ?? Quality() }
        }
        if preference == nil { items = source } else {
            var seen = Set<String>()
            items = source.compactMap { item in
                guard let key = item.titleKey, let copies = copiesByTitle[key] else { return item }
                guard seen.insert(key).inserted else { return nil }
                // The newest copy decides when the title was added.
                var chosen = copies[0]
                chosen.addedAt = copies.compactMap(\.addedAt).max()
                return chosen
            }
        }
        self.copiesByTitle = copiesByTitle
        for (i, item) in items.enumerated() {
            byKey[item.ratingKey] = i
            if preference != nil, let key = item.titleKey { for copy in copiesByTitle[key] ?? [] { byKey[copy.ratingKey] = i } }
            for guid in item.guids {
                guard let (source, id) = Self.split(guid.id) else { continue }
                // IMDb ids are unique across films and series. TMDB and TVDB number them separately.
                let key = source == "imdb" ? "imdb:\(id)" : "\(source):\(item.kind.rawValue):\(id)"
                byID[key, default: []].append(i)
            }
            for title in Set([item.title, item.originalTitle ?? item.title].map(Self.normalise)) where !title.isEmpty {
                byTitle["\(item.kind.rawValue):\(title)", default: []].append(i)
            }
            if let studio = item.studio { byStudio[Self.normalise(studio), default: []].append(i) }
        }
    }

    public subscript(ratingKey: String) -> MediaItem? { byKey[ratingKey].map { items[$0] } }

    /// Every copy of the title, most wanted first. Just the item itself when there's only one.
    public func copies(of item: MediaItem) -> [MediaItem] {
        item.titleKey.flatMap { copiesByTitle[$0] } ?? [self[item.ratingKey] ?? item]
    }

    /// Whether the server's lists have been read far enough to know about this item.
    public func contains(_ ratingKey: String) -> Bool { byKey[ratingKey] != nil }

    /// Drops repeats of a title from a row. A series is replaced by its fullest copy.
    public func unique(_ row: [MediaItem]) -> [MediaItem] {
        guard preference != nil else { return row }
        var seen = Set<String>()
        return row.compactMap { item in
            guard seen.insert(item.titleKey ?? item.ratingKey).inserted else { return nil }
            return item.kind == .show ? copies(of: item)[0] : item
        }
    }

    /// What to say about an item's quality: the best copy owned, or its own when copies are listed apart.
    public func quality(of item: MediaItem) -> Quality? {
        if preference != nil, let copies = item.titleKey.flatMap({ copiesByTitle[$0] }) {
            return copies.compactMap(\.quality).reduce(nil) { best, q in best.map { Quality.isBetter(q, than: $0) ? q : $0 } ?? q }
        }
        if preference == nil, let key = item.titleKey, let own = copiesByTitle[key]?.first(where: { $0.ratingKey == item.ratingKey }) { return own.quality }
        return self[item.ratingKey]?.quality
    }

    static func split(_ guid: String) -> (String, String)? {
        guard let range = guid.range(of: "://") else { return nil }
        return (String(guid[..<range.lowerBound]), String(guid[range.upperBound...]))
    }

    static func normalise(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "&", with: "and")
            .filter { $0.isLetter || $0.isNumber }
    }

    /// Library items on the list, in list order, each once.
    public func match(_ entries: [ListEntry]) -> [MediaItem] {
        var seen = Set<Int>(), result: [MediaItem] = []
        for entry in entries {
            for i in indices(for: entry) where seen.insert(i).inserted { result.append(items[i]) }
        }
        return result
    }

    func indices(for entry: ListEntry) -> [Int] {
        if let imdb = entry.imdb, let hit = byID["imdb:\(imdb)"] { return hit }
        for (source, id) in [("tmdb", entry.tmdb), ("tvdb", entry.tvdb)] {
            guard let id else { continue }
            if let kind = entry.kind {
                if let hit = byID["\(source):\(kind.rawValue):\(id)"] { return hit }
            } else {
                let movie = byID["\(source):movie:\(id)"], show = byID["\(source):show:\(id)"]
                if let only = movie ?? show, movie == nil || show == nil { return only }
            }
        }
        // Title and year is a last resort. A year is required, and an item that carries ids of its own
        // that disagree with the entry's is a different title with the same name.
        guard let title = entry.title, let year = entry.year else { return [] }
        let kinds = entry.kind.map { [$0] } ?? [.movie, .show]
        for kind in kinds {
            let hits = (byTitle["\(kind.rawValue):\(Self.normalise(title))"] ?? []).filter { i in
                guard let itemYear = items[i].year, abs(itemYear - year) <= 1 else { return false }
                return !conflicts(items[i], entry)
            }
            if !hits.isEmpty { return hits }
        }
        return []
    }

    private func conflicts(_ item: MediaItem, _ entry: ListEntry) -> Bool {
        item.guids.contains { guid in
            guard let (source, id) = Self.split(guid.id) else { return false }
            switch source {
            case "imdb": return entry.imdb.map { $0 != id } ?? false
            case "tmdb": return entry.tmdb.map { String($0) != id } ?? false
            case "tvdb": return entry.tvdb.map { String($0) != id } ?? false
            default: return false
            }
        }
    }

    /// Exact studio names, ignoring case and punctuation, in library order.
    public func studios(_ names: [String]) -> [MediaItem] {
        Set(names.map(Self.normalise)).flatMap { byStudio[$0] ?? [] }.sorted().map { items[$0] }
    }
}
