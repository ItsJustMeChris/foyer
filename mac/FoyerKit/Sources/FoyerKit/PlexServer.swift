import Foundation

public struct PlexServer: Sendable, Hashable {
    public var id: String
    public var name: String
    public var baseURL: URL
    public var token: String
    public var isLocal: Bool
    public var identity: ClientIdentity

    public init(id: String, name: String, baseURL: URL, token: String, isLocal: Bool, identity: ClientIdentity) {
        self.id = id; self.name = name; self.baseURL = baseURL; self.token = token
        self.isLocal = isLocal; self.identity = identity
    }

    /// Tries every advertised address at once and keeps the best one that answers:
    /// local first, then remote, then Plex's relay.
    public static func connect(to info: PlexServerInfo, identity: ClientIdentity, session: URLSession = .shared) async throws -> PlexServer {
        func rank(_ c: PlexConnection) -> Int { c.relay ? 2 : (c.local ? 0 : 1) }
        let candidates = info.connections.compactMap { c in URL(string: c.uri).map { (c, $0) } }
        guard let token = info.accessToken, !candidates.isEmpty else { throw FoyerError.unreachable(info.name) }

        return try await withThrowingTaskGroup(of: (PlexConnection, URL)?.self) { group in
            for (connection, url) in candidates {
                group.addTask {
                    var request = URLRequest(url: url.appending(path: "identity"), timeoutInterval: connection.relay ? 8 : 5)
                    request.setValue("application/json", forHTTPHeaderField: "Accept")
                    guard let (data, response) = try? await session.data(for: request),
                          (response as? HTTPURLResponse)?.statusCode == 200,
                          let reply = try? JSONDecoder().decode(MediaContainer.Envelope.self, from: data),
                          // Another device may now hold this address; don't hand it our token.
                          reply.MediaContainer.machineIdentifier == info.clientIdentifier
                    else { return nil }
                    return (connection, url)
                }
            }
            var best: (PlexConnection, URL)?
            var deadline: ContinuousClock.Instant?
            for try await result in group {
                if let result, best.map({ rank(result.0) < rank($0.0) }) ?? true { best = result }
                if let best, rank(best.0) == 0 { break }
                // Something worse than local answered. Give local addresses a moment, then settle.
                if best != nil {
                    let now = ContinuousClock.now
                    if let deadline, now > deadline { break }
                    if deadline == nil {
                        deadline = now + .milliseconds(700)
                        group.addTask { try? await Task.sleep(for: .milliseconds(750)); return nil }
                    }
                }
            }
            group.cancelAll()
            guard let best else { throw FoyerError.unreachable(info.name) }
            return PlexServer(id: info.clientIdentifier, name: info.name, baseURL: best.1, token: token,
                              isLocal: best.0.local, identity: identity)
        }
    }

    // MARK: Requests

    public func url(_ path: String, _ query: [(String, String?)] = [], authenticated: Bool = false) -> URL {
        // `path` may already carry a query (hub keys do), so resolve it rather than appending.
        let base = baseURL.absoluteString.hasSuffix("/") ? String(baseURL.absoluteString.dropLast()) : baseURL.absoluteString
        let url = URL(string: base + (path.hasPrefix("/") ? path : "/" + path)) ?? baseURL
        return url.adding(query + (authenticated ? [("X-Plex-Token", token)] : []))
    }

    func request(_ url: URL, method: String = "GET", extraHeaders: [String: String] = [:]) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 30)
        r.httpMethod = method
        identity.headers.merging(extraHeaders) { $1 }.forEach { r.setValue($1, forHTTPHeaderField: $0) }
        r.setValue(token, forHTTPHeaderField: "X-Plex-Token")
        return r
    }

    func container(_ path: String, _ query: [(String, String?)] = [], extraHeaders: [String: String] = [:]) async throws -> MediaContainer {
        let (data, _) = try await HTTP.data(request(url(path, query), extraHeaders: extraHeaders), session: .shared, label: name)
        do { return try JSONDecoder().decode(MediaContainer.Envelope.self, from: data).MediaContainer }
        catch { throw FoyerError.badResponse }
    }

    func send(_ method: String, _ path: String, _ query: [(String, String?)] = [], extraHeaders: [String: String] = [:]) async throws {
        _ = try await HTTP.data(request(url(path, query), method: method, extraHeaders: extraHeaders), session: .shared, label: name)
    }

    /// Resized artwork, rendered by the server.
    public func imageURL(_ path: String?, width: Int, height: Int, fit: Bool = false) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        return url("/photo/:/transcode", [
            ("url", path), ("width", String(width)), ("height", String(height)),
            ("minSize", fit ? "0" : "1"), ("upscale", "1"), ("format", fit ? "png" : "jpeg"),
        ], authenticated: true)
    }

    // MARK: Browsing

    public func sections() async throws -> [LibrarySection] {
        try await container("/library/sections").sections.filter(\.isVideo)
    }

    /// Home rows, minus the ones Foyer draws itself and anything that isn't from the library.
    public func homeHubs() async throws -> [Hub] {
        let hubs = try await container("/hubs", [("count", "20"), ("includeGuids", "1"), ("excludeContinueWatching", "1")]).hubs
        return Self.clean(hubs)
    }

    public func continueWatching() async throws -> [MediaItem] {
        let c = try await container("/hubs/continueWatching", [("count", "40"), ("includeGuids", "1")])
        let items = c.hubs.isEmpty ? c.items : c.hubs.flatMap(\.items)
        return items.filter(\.isPlayable)
    }

    public func sectionHubs(_ key: String) async throws -> [Hub] {
        Self.clean(try await container("/hubs/sections/\(key)", [("count", "20")]).hubs)
    }

    static func clean(_ hubs: [Hub]) -> [Hub] {
        hubs.compactMap { hub in
            var hub = hub
            hub.items = hub.items.filter { $0.kind.isVideo }
            let id = hub.identifier.lowercased()
            let redundant = id.contains("continuewatching") || id.contains("inprogress") || id.contains("ondeck")
            return hub.items.isEmpty || redundant ? nil : hub
        }
    }

    public typealias Page = MediaPage

    public func items(section: String, kind: MediaKind, sort: String = "titleSort", filters: [(String, String)] = [],
                      start: Int = 0, size: Int = 120, includeGuids: Bool = false) async throws -> Page {
        var query: [(String, String?)] = [("type", Self.typeNumber(kind)), ("sort", sort)]
        query += filters.map { ($0.0, Optional($0.1)) }
        if includeGuids { query += [("includeGuids", "1"), ("excludeElements", "Director,Writer,Role,Country,Producer")] }
        query += [("X-Plex-Container-Start", String(start)), ("X-Plex-Container-Size", String(size))]
        let c = try await container("/library/sections/\(section)/all", query)
        return Page(items: c.items, total: c.totalSize ?? c.size)
    }

    /// A whole library, newest first, ready to index. Four pages load at once, so a big library doesn't take minutes.
    public func allItems(in section: LibrarySection, pageSize: Int = 500) async throws -> [MediaItem] {
        @Sendable func page(_ start: Int) async throws -> Page {
            var page = try await items(section: section.key, kind: section.kind, sort: "addedAt:desc", start: start, size: pageSize, includeGuids: true)
            // Work out quality now, so the file details needn't be kept.
            page.items = page.items.map { var item = $0; item.librarySectionID = section.key; return item.indexed(library: section.title) }
            return page
        }
        let first = try await page(0)
        // The server may send smaller pages than asked for.
        guard !first.items.isEmpty, first.items.count < first.total else { return first.items }
        var starts = stride(from: first.items.count, to: first.total, by: first.items.count).makeIterator()
        return try await withThrowingTaskGroup(of: (Int, [MediaItem]).self) { group in
            var pages = [(0, first.items)]
            func addNext() { if let start = starts.next() { group.addTask { (start, try await page(start).items) } } }
            for _ in 0..<4 { addNext() }
            while let done = try await group.next() { pages.append(done); addNext() }
            return pages.sorted { $0.0 < $1.0 }.flatMap(\.1)
        }
    }

    static func typeNumber(_ kind: MediaKind) -> String {
        switch kind { case .show: "2"; case .season: "3"; case .episode: "4"; case .collection: "18"; default: "1" }
    }

    public func filterValues(section: String, filter: String, kind: MediaKind) async throws -> [FilterValue] {
        try await container("/library/sections/\(section)/\(filter)", [("type", kind == .show ? "2" : "1")]).values
    }

    public func collections(section: String) async throws -> [MediaItem] {
        try await container("/library/sections/\(section)/collections", [("includeGuids", "1")]).items
    }

    /// Items behind a hub's "see all" key.
    public func items(at keys: [String]) async throws -> [MediaItem] {
        if keys.count == 1 { return try await items(at: keys[0]) }
        let rows = try await withThrowingTaskGroup(of: [MediaItem].self) { group in
            for key in keys { group.addTask { try await items(at: key) } }
            return try await group.reduce(into: []) { $0 += $1 }
        }
        return rows.sorted { ($0.addedAt ?? 0) > ($1.addedAt ?? 0) }
    }

    public func items(at key: String, limit: Int = 200) async throws -> [MediaItem] {
        try await container(key, [("X-Plex-Container-Start", "0"), ("X-Plex-Container-Size", String(limit))]).items
            .filter { $0.kind.isVideo }
    }

    static let detail: [(String, String?)] = [
        ("includeGuids", "1"), ("includeChapters", "1"), ("includeMarkers", "1"), ("includeExtras", "1"), ("includeOnDeck", "1"),
    ]

    public func item(_ ratingKey: String) async throws -> MediaItem {
        let c = try await container("/library/metadata/\(ratingKey)", Self.detail)
        guard let item = c.items.first else { throw FoyerError.http(404, "That title is no longer in your library") }
        return item
    }

    public func children(_ ratingKey: String) async throws -> [MediaItem] {
        try await container("/library/metadata/\(ratingKey)/children").items
    }

    public func related(_ ratingKey: String) async throws -> [Hub] {
        Self.clean(try await container("/library/metadata/\(ratingKey)/related", [("count", "20")]).hubs)
    }

    public func collectionItems(_ ratingKey: String) async throws -> [MediaItem] {
        try await container("/library/collections/\(ratingKey)/items", [("includeGuids", "1")]).items
    }

    public func personItems(_ personID: String) async throws -> [MediaItem] {
        try await container("/library/people/\(personID)/media").items.filter { $0.kind == .movie || $0.kind == .show }
    }

    public func search(_ text: String) async throws -> [Hub] {
        let c = try await container("/hubs/search", [("query", text), ("limit", "24"), ("includeCollections", "1")])
        let order: [MediaKind] = [.movie, .show, .episode, .collection]
        return Self.clean(c.hubs)
            .filter { hub in hub.items.first.map { order.contains($0.kind) } ?? false }
            .sorted { (order.firstIndex(of: $0.items[0].kind) ?? 9) < (order.firstIndex(of: $1.items[0].kind) ?? 9) }
    }

    // MARK: Playlists

    public func playlists() async throws -> [MediaItem] {
        try await container("/playlists", [("playlistType", "video")]).items
    }

    public func playlistItems(_ ratingKey: String) async throws -> [MediaItem] {
        try await container("/playlists/\(ratingKey)/items").items.filter(\.isPlayable)
    }

    func libraryURI(_ ratingKeys: [String]) -> String {
        "server://\(id)/com.plexapp.plugins.library/library/metadata/\(ratingKeys.joined(separator: ","))"
    }

    public func addToPlaylist(_ playlist: String, ratingKeys: [String]) async throws {
        try await send("PUT", "/playlists/\(playlist)/items", [("uri", libraryURI(ratingKeys))])
    }

    public func createPlaylist(title: String, ratingKeys: [String]) async throws {
        try await send("POST", "/playlists", [("type", "video"), ("title", title), ("smart", "0"), ("uri", libraryURI(ratingKeys))])
    }

    // MARK: State

    private static let library = "com.plexapp.plugins.library"

    public func setWatched(_ watched: Bool, ratingKey: String) async throws {
        try await send("PUT", watched ? "/:/scrobble" : "/:/unscrobble", [("identifier", Self.library), ("key", ratingKey)])
    }

    /// 0–10, or nil to clear.
    public func rate(_ ratingKey: String, _ rating: Double?) async throws {
        try await send("PUT", "/:/rate", [("identifier", Self.library), ("key", ratingKey), ("rating", String(rating ?? -1))])
    }

    public func removeFromContinueWatching(_ ratingKey: String) async throws {
        try await send("PUT", "/actions/removeFromContinueWatching", [("ratingKey", ratingKey)])
    }

    public func selectStreams(part: Int, audio: Int? = nil, subtitle: Int? = nil) async throws {
        try await send("PUT", "/library/parts/\(part)", [
            ("audioStreamID", audio.map(String.init)), ("subtitleStreamID", subtitle.map(String.init)), ("allParts", "1"),
        ])
    }
}
