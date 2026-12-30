import Foundation

private typealias Row = [String: Any]
private extension Dictionary where Key == String, Value == Any {
    func rows(_ key: String) -> [Row] { self[key] as? [Row] ?? [] }
    func row(_ key: String) -> Row { self[key] as? Row ?? [:] }
    func number(_ key: String) -> Int? { (self[key] as? NSNumber)?.intValue ?? (self[key] as? String).flatMap(Int.init) }
    func text(_ key: String) -> String? { self[key] as? String }
}

public struct KinoProvider: MediaProvider {
    public let provider = ProviderKind.kino
    public let id = "kino-watch"
    public let name = "Kino.watch"
    public let isLocal = false
    private let client: KinoClient
    public init(client: KinoClient) { self.client = client }

    public func imageURL(_ path: String?, width: Int, height: Int, fit: Bool) -> URL? {
        guard let path, var parts = URLComponents(string: path), parts.host != nil,
              ["http","https"].contains(parts.scheme), parts.user == nil, parts.password == nil else { return nil }
        parts.scheme = "https"
        return parts.url
    }

    public func sections() async throws -> [LibrarySection] {
        [LibrarySection(key: "movie", title: "Films", kind: .movie), LibrarySection(key: "serial", title: "Series", kind: .show)]
    }

    private func read(_ path: String, _ query: [(String, String?)] = []) async throws -> Row {
        let data = try await client.get(path, query)
        guard let doc = try JSONSerialization.jsonObject(with: data) as? Row else { throw KinoError.invalid }
        if let status = doc.number("status"), status >= 400 { throw KinoError.unavailable }
        return doc
    }

    private static func title(_ row: Row) -> MediaItem? {
        guard let id = row.number("id"), let text = row.text("title") else { return nil }
        let show = row.text("type")?.contains("serial") == true || !row.rows("seasons").isEmpty
        let titles = text.components(separatedBy: " / ")
        let key = "kino-\(id)"
        var item = MediaItem(ratingKey: key, kind: show ? .show : .movie, title: titles.first ?? text, year: row.number("year"))
        item.key = key; item.guid = "kino://\(id)"; item.originalTitle = titles.count > 1 ? titles.last : nil
        if let imdb = row.number("imdb"), imdb > 0 { item.guids = [ExternalID(id: "imdb://tt" + String(format: "%07lld", imdb))] }
        item.librarySectionID = show ? "serial" : "movie"
        item.summary = row.text("plot"); item.rating = (row["imdb_rating"] as? NSNumber)?.doubleValue
        item.addedAt = row.number("updated_at") ?? row.number("updated") ?? row.number("created_at")
        item.genres = row.rows("genres").compactMap { $0.text("title").map { Tag(tag: $0) } }
        let posters = row.row("posters")
        item.thumb = posters.text("big") ?? posters.text("medium") ?? posters.text("small")
        item.art = row.row("backgrounds").text("big") ?? row.text("background") ?? item.thumb
        item.childCount = show ? (row.number("seasons") ?? row.rows("seasons").count) : nil
        item.duration = (row.row("duration").number(show ? "average" : "total") ?? row.number("duration")).map { $0 * 1000 }
        applyProgress(row, to: &item)
        return item
    }

    private static func applyProgress(_ video: Row, to item: inout MediaItem) {
        let watching = video.row("watching")
        let watched = (watching.number("status") ?? video.number("watched")) == 1
        item.viewCount = watched ? 1 : nil
        if !watched, let time = watching.number("time") ?? video.number("time"), time > 0 { item.viewOffset = time * 1000 }
    }

    private func shelf(_ path: String, _ label: String, section: String? = nil, query: [(String,String?)] = []) async throws -> Hub {
        var params = query
        if let section { params.append(("type",section)) }
        let doc = try await read(path, params)
        return Hub(id: path + (section ?? ""), title: label, items: doc.rows("items").compactMap(Self.title))
    }

    public func homeHubs() async throws -> [Hub] {
        async let films = shelf("items/fresh", "New films", section: "movie")
        async let shows = shelf("items/fresh", "New series", section: "serial")
        async let popular = try? shelf("items/popular", "Popular on Kino.watch")
        return try await [films, shows, popular].compactMap { $0 }.filter { !$0.items.isEmpty }
    }

    public func sectionHubs(_ key: String) async throws -> [Hub] {
        async let fresh = shelf("items/fresh", "Recently added", section: key)
        async let hot = shelf("items/hot", "Trending", section: key)
        return try await [fresh, hot]
    }

    public func continueWatching() async throws -> [MediaItem] {
        async let movies = try? shelf("watching/movies", "")
        async let serials = try? shelf("watching/serials", "")
        let films = await movies?.items ?? []
        let shows = await serials?.items ?? []
        // Limit follow-up calls to recent shows. Load episode metadata without signed video links.
        let episodes = await withTaskGroup(of: (Int, MediaItem?).self) { group in
            for (i,show) in shows.prefix(5).enumerated() {
                group.addTask { (i, try? await load(show.ratingKey, links: false).onDeck?.items.first) }
            }
            var found: [(Int,MediaItem?)] = []
            for await pair in group { found.append(pair) }
            return found.sorted { $0.0 < $1.0 }.compactMap(\.1)
        }
        return films + episodes
    }

    public func search(_ text: String) async throws -> [Hub] {
        let results = try await shelf("items/search", "Results", query: [("q",text)])
        return [.movie, .show].compactMap { (kind: MediaKind) in
            let items = results.items.filter { $0.kind == kind }
            return items.isEmpty ? nil : Hub(id: kind.rawValue, title: kind == .movie ? "Films" : "Series", items: items)
        }
    }

    public func items(section: String, kind: MediaKind, sort: String, filters: [(String,String)], start: Int, size: Int, includeGuids: Bool) async throws -> MediaPage {
        let order = ["titleSort":"title", "originallyAvailableAt:desc":"year-", "audienceRating:desc":"rating-"][sort] ?? "created-"
        let count = max(1, min(size, 40))
        let data = try await read("items", [("type",section), ("sort",order), ("page",String(start / count + 1)), ("perpage",String(count))])
        let items = data.rows("items").compactMap(Self.title)
        return MediaPage(items: items, total: data.row("pagination").number("total") ?? start + items.count)
    }

    public func related(_ key: String) async throws -> [Hub] {
        let id = try KinoKey(key).id
        let related = try await shelf("items/similar", "More like this", query: [("id",id)])
        return related.items.isEmpty ? [] : [related]
    }

    private func detail(_ key: KinoKey, links: Bool) async throws -> Row {
        let doc = try await read("items/" + key.id, [("nolinks",links ? "0" : "1")])
        let row = doc.row("item")
        guard row.number("id").map(String.init) == key.id else { throw KinoError.invalid }
        return row
    }

    private static func episodes(_ season: Row, number: Int, show: MediaItem) -> [(MediaItem, Row)] {
        season.rows("episodes").enumerated().map { offset, video in
            let n = video.number("number") ?? offset + 1
            let parent = "\(show.ratingKey)-s\(number)"
            var episode = MediaItem(ratingKey: "\(parent)-e\(n)", kind: .episode, title: video.text("title") ?? "Episode \(n)")
            episode.key = episode.ratingKey; episode.parentIndex = number; episode.index = n
            episode.parentRatingKey = parent; episode.grandparentRatingKey = show.ratingKey
            episode.seriesGuids = show.guids
            episode.grandparentTitle = show.title; episode.grandparentThumb = show.thumb; episode.grandparentArt = show.art
            episode.thumb = video.text("thumbnail"); episode.summary = video.text("plot")
            episode.duration = video.number("duration").map { $0 * 1000 }
            applyProgress(video, to: &episode)
            return (episode,video)
        }
    }

    public func children(_ ratingKey: String) async throws -> [MediaItem] {
        let key = try KinoKey(ratingKey), row = try await detail(key, links: false)
        guard let show = Self.title(row) else { throw KinoError.invalid }
        var result: [MediaItem] = []
        for (offset, season) in row.rows("seasons").enumerated() {
            let number = season.number("number") ?? offset + 1
            if key.season == number { return Self.episodes(season, number: number, show: show).map(\.0) }
            var item = MediaItem(ratingKey: "\(show.ratingKey)-s\(number)", kind: .season, title: season.text("title") ?? "Season \(number)")
            item.key = item.ratingKey; item.index = number; item.parentRatingKey = show.ratingKey; item.parentTitle = show.title
            item.thumb = show.thumb; item.leafCount = season.rows("episodes").count
            result.append(item)
        }
        return key.season == nil ? result : []
    }

    public func item(_ ratingKey: String) async throws -> MediaItem {
        try await load(ratingKey, links: true)
    }

    private func load(_ ratingKey: String, links: Bool) async throws -> MediaItem {
        let key = try KinoKey(ratingKey)
        let row = try await detail(key, links: links)
        guard var item = Self.title(row) else { throw KinoError.invalid }
        var video = row.rows("videos").first ?? [:]
        if item.kind == .show {
            let episodes = row.rows("seasons").enumerated().flatMap { offset, season in
                Self.episodes(season, number: season.number("number") ?? offset + 1, show: item)
            }
            if key.episode == nil {
                if let next = episodes.first(where: { $0.0.progress != nil }) ?? episodes.first(where: { !$0.0.isWatched }) {
                    item.onDeck = ItemList(items: [next.0])
                }
                return item
            }
            guard let match = episodes.first(where: { $0.0.ratingKey == ratingKey }) else { throw KinoError.noVideo }
            (item,video) = match
        } else {
            if let duration = video.number("duration") { item.duration = duration * 1000 }
            Self.applyProgress(video, to: &item)
        }
        item.versions = Self.versions(video.rows("files"))
        if links, item.versions.isEmpty, let mid = video.number("id") ?? video.number("mid") {
            let links = try await read("items/media-links", [("mid",String(mid))])
            item.versions = Self.versions(links.rows("files"))
        }
        return item
    }

    private static func versions(_ files: [Row]) -> [MediaVersion] {
        files.enumerated().compactMap { offset, file in
            let urls = file.row("urls").merging(file.row("url")) { a,_ in a }
            // The standard HLS playlist resumes reliably with mpv. HLS4 can stall at
            // its multi-track master, and progressive MP4 can stall on remote seeks.
            guard let url = ["hls","hls2","http","hls4"].compactMap({ urls.text($0) }).first(where: validStream) else { return nil }
            let height = file.number("h") ?? file.text("quality").flatMap { Int($0.prefix(while: \.isNumber)) }
            let part = MediaPart(id: offset, key: url)
            var version = MediaVersion(id: offset, part: part, height: height, codec: file.text("codec"))
            version.width = file.number("w")
            return version
        }
    }

    private static func validStream(_ text: String) -> Bool {
        guard let url = URL(string: text) else { return false }
        return url.scheme == "https" && url.host != nil && url.user == nil && url.password == nil
    }

    public func playbackSource(for item: MediaItem, media: Int, part: Int, quality: PlaybackQuality) async throws -> PlaybackSource {
        guard item.versions.indices.contains(media), let key = item.versions[media].parts.first?.key,
              Self.validStream(key), let url = URL(string: key) else { throw KinoError.noVideo }
        return PlaybackSource(url: url, method: .directPlay, sessionID: UUID().uuidString, externalSubtitles: [])
    }

    public func reportTimeline(item: MediaItem, state: PlaybackState, time: Int, duration: Int, session: String) async throws {
        guard time > 0, state != .buffering else { return }
        let key = try KinoKey(item.ratingKey)
        var params: [(String,String?)] = [("id",key.id), ("video",String(key.episode ?? 1)), ("time",String(time / 1000))]
        if let season = key.season { params.append(("season",String(season))) }
        _ = try await client.get("watching/marktime",params)
    }
}

private struct KinoKey {
    let id: String
    let season: Int?
    let episode: Int?
    init(_ key: String) throws {
        guard let match = key.wholeMatch(of: /kino-([0-9]+)(?:-s([0-9]+)(?:-e([0-9]+))?)?/) else { throw KinoError.invalid }
        id = String(match.1); season = match.2.flatMap { Int($0) }; episode = match.3.flatMap { Int($0) }
    }
}
