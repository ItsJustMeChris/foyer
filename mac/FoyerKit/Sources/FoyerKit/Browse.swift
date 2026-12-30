import Foundation

/// The rows on a library's Browse tab, worked out from the saved index so they show without asking the server.
/// The web app has the same rules in browse.ts; both are checked against shared/fixtures/browse.json.
public struct BrowseRow: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    /// What the row shows. Some rows pick differently each day.
    public var items: [MediaItem]
    /// What "See all" shows, best first.
    public var all: [MediaItem]

    private static let shown = 30, pool = 150, most = 300, fewest = 6

    /// `day` is any number that changes daily.
    public static func rows(_ items: [MediaItem], day: Int) -> [BrowseRow] {
        let ranked = items.map { ($0, standing($0)) }.sorted { ($0.1, $1.0.ratingKey) > ($1.1, $0.0.ratingKey) }
        var rows: [BrowseRow] = [], used = Set<String>()

        func add(_ id: String, _ title: String, varies: Bool = true, _ belongs: (MediaItem, Double) -> Bool) {
            let all = ranked.filter { belongs($0.0, $0.1) }.map(\.0)
            // A row needs enough titles to be worth having, and enough left out to mean something.
            guard all.count >= fewest, all.count * 4 <= items.count * 3 else { return }
            var picks = Array(all.prefix(pool))
            let fresh = picks.filter { !used.contains($0.ratingKey) }
            if fresh.count >= fewest { picks = fresh }
            if varies { picks = picks.map { ($0, shuffle($0, day)) }.sorted { ($0.1, $0.0.ratingKey) < ($1.1, $1.0.ratingKey) }.map(\.0) }
            picks = Array(picks.prefix(shown))
            // Only the ones in view without scrolling count as seen.
            used.formUnion(picks.prefix(10).map(\.ratingKey))
            rows.append(BrowseRow(id: id, title: title, items: picks, all: Array(all.prefix(most))))
        }

        let famous = Set(ranked.prefix(min(100, items.count / 4)).map(\.0.ratingKey))
        add("gems", "Unwatched hidden gems") { $1 >= 7 && $0.isUntouched && !famous.contains($0.ratingKey) }
        add("top", "Highest rated", varies: false) { $1 >= 7.5 }
        add("hdr", "Best in 4K HDR and Dolby Vision", varies: false) { item, _ in item.quality.map { $0.lines >= 2160 && $0.range != .standard } ?? false }
        add("short", "Under 100 minutes") { item, _ in item.kind == .movie && (40 * 60_000..<100 * 60_000).contains(item.duration ?? 0) }

        func common(_ values: (MediaItem) -> [String], _ count: Int) -> [String] {
            var seen: [String: Int] = [:]
            for item in items { for value in Set(values(item)) { seen[value, default: 0] += 1 } }
            let enough = seen.filter { $0.value >= fewest && $0.value * 4 <= items.count * 3 }
            return enough.sorted { a, b in a.value != b.value ? a.value > b.value : a.key < b.key }.prefix(count).map(\.key)
        }
        func decade(_ item: MediaItem) -> String? { item.year.flatMap { $0 >= 1900 ? String($0 / 10 * 10) : nil } }
        let genres = common({ item in item.genres.map(\.tag).filter { $0 != "Short" && $0 != "TV Movie" } }, 6)
        let studios = common({ item in item.studio.map { [$0] } ?? [] }, 4)
        let decades = common({ item in decade(item).map { [$0] } ?? [] }, 6).sorted(by: >)
        // Mixed together, so it isn't six genres in a row.
        for i in 0..<6 {
            if i < genres.count { add("genre:\(genres[i])", genres[i]) { item, _ in item.genres.contains { $0.tag == genres[i] } } }
            if i < decades.count { add("decade:\(decades[i])", "The \(decades[i])s") { item, _ in decade(item) == decades[i] } }
            if i < studios.count { add("studio:\(studios[i])", "From \(studios[i])") { item, _ in item.studio == studios[i] } }
        }
        return rows
    }

    /// How highly to rank a title. Servers don't say how many people voted, so a lone high score is weak
    /// evidence: a film scored 10 by three people would top every row. Two scores that agree are better,
    /// and series, which only ever have one, count for more when Plex holds artwork and several episodes.
    static func standing(_ item: MediaItem) -> Double {
        if let critics = item.rating, let audience = item.audienceRating { return min(critics, audience) }
        guard let only = item.audienceRating ?? item.rating, only < 9.8 else { return 0 }
        return item.kind == .show && item.clearLogo != nil && (item.leafCount ?? 0) >= 5 ? only : max(0, only - 1.5)
    }

    /// FNV-1a: the same order all day, a different one tomorrow, and easy to match on the web.
    static func shuffle(_ item: MediaItem, _ day: Int) -> UInt32 {
        "\(day):\(item.ratingKey)".utf8.reduce(2_166_136_261) { ($0 ^ UInt32($1)) &* 16_777_619 }
    }
}

extension MediaItem {
    /// Not watched, and not started either.
    var isUntouched: Bool { (viewCount ?? 0) == 0 && (viewOffset ?? 0) == 0 && (viewedLeafCount ?? 0) == 0 }
}

extension LibraryIndex {
    /// One library's titles, each as the copy that's in that library.
    public func items(inSection key: String) -> [MediaItem] {
        guard preference != nil else { return items.filter { $0.librarySectionID == key } }
        return items.compactMap { copies(of: $0).first { $0.librarySectionID == key } }
    }
}
