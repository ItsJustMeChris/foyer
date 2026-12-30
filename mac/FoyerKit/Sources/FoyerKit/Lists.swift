import Foundation

/// One title on somebody's list, before it's matched to the library.
public struct ListEntry: Codable, Hashable, Sendable {
    public var imdb: String?
    public var tmdb: Int?
    public var tvdb: Int?
    public var title: String?
    public var year: Int?
    public var kind: MediaKind?

    public init(imdb: String? = nil, tmdb: Int? = nil, tvdb: Int? = nil, title: String? = nil, year: Int? = nil, kind: MediaKind? = nil) {
        self.imdb = imdb; self.tmdb = tmdb; self.tvdb = tvdb; self.title = title; self.year = year; self.kind = kind
    }
}

// MARK: - Where a list URL points

public struct ListLocation: Hashable, Sendable {
    public enum Provider: String, Sendable { case imdb, mdblist, trakt, tmdb, feed, json, unsupported }
    public var provider: Provider
    public var fetchURL: URL?
    public var name: String
    public var help: String?
    /// A page the user can export a file from, when Foyer can't read the list itself.
    public var exportPage: URL?

    /// Accepts the address of a list's web page, as people copy it from the browser.
    public init?(_ text: String) {
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if raw.wholeMatch(of: /ls[0-9]{1,16}/) != nil { raw = "https://www.imdb.com/list/" + raw }
        if !raw.contains("://") { raw = "https://" + raw }
        guard let url = URL(string: raw), let host = url.host()?.lowercased(), host.contains("."), ["http", "https"].contains(url.scheme) else { return nil }
        let parts = url.path().split(separator: "/").map(String.init)
        func on(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        func pretty(_ slug: String) -> String {
            slug.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }

        if on("mdblist.com"), parts.count >= 3, parts[0] == "lists" {
            provider = .mdblist
            name = pretty(parts[2])
            fetchURL = URL(string: "https://mdblist.com/lists/\(parts[1])/\(parts[2])/json")
        } else if on("trakt.tv") {
            provider = .trakt
            let api = "https://api.trakt.tv"
            if parts.count >= 4, parts[0] == "users", parts[2] == "lists" {
                name = pretty(parts[3])
                fetchURL = URL(string: "\(api)/users/\(parts[1])/lists/\(parts[3])/items/movie,show")
            } else if parts.count >= 3, parts[0] == "users", ["watchlist", "favorites"].contains(parts[2]) {
                name = "\(parts[1])’s \(parts[2])"
                fetchURL = URL(string: "\(api)/users/\(parts[1])/\(parts[2])/movie,show")
            } else if parts.count >= 2, parts[0] == "lists" {
                let id = parts.last!
                name = pretty(id)
                fetchURL = URL(string: "\(api)/lists/\(id)/items/movie,show")
            } else if parts.count >= 2, ["movies", "shows"].contains(parts[0]), ["trending", "popular", "anticipated"].contains(parts[1]) {
                name = "\(pretty(parts[1])) \(parts[0])"
                fetchURL = URL(string: "\(api)/\(parts[0])/\(parts[1])")
            } else {
                provider = .unsupported
                name = host
                help = "That Trakt page isn't a list. Open the list itself and copy its address."
            }
        } else if on("themoviedb.org"), parts.count >= 2, ["list", "collection"].contains(parts[0]),
                  let id = Int(parts[1].prefix { $0.isNumber }) {
            provider = .tmdb
            name = pretty(String(parts[1].drop { $0.isNumber || $0 == "-" }))
            if name.isEmpty { name = "TMDB \(parts[0]) \(id)" }
            fetchURL = URL(string: "https://api.themoviedb.org/3/\(parts[0])/\(id)")
        } else if on("imdb.com") {
            // Only the canonical public URL goes to Watcharr, without share parameters.
            let localised = parts.first?.lowercased().wholeMatch(of: /[a-z]{2}(-[a-z]{2})?/) != nil
            let path = parts.dropFirst(localised ? 1 : 0).joined(separator: "/")
            if let list = path.wholeMatch(of: /list\/(ls[0-9]{1,16})(?:\/export)?/) {
                provider = .imdb
                name = "IMDb list \(list.1)"
                fetchURL = URL(string: "https://www.imdb.com/list/\(list.1)/")
            } else if let user = path.wholeMatch(of: /user\/(ur[0-9]{1,16}|p\.[a-zA-Z0-9_-]{1,64})\/watchlist/) {
                provider = .imdb
                name = "IMDb watchlist \(user.1)"
                fetchURL = URL(string: "https://www.imdb.com/\(path)/")
            } else if path == "chart/top" || path == "chart/toptv" {
                let tv = path == "chart/toptv"
                provider = .mdblist
                name = tv ? "IMDb Top 250 TV" : "IMDb Top 250 Movies"
                fetchURL = URL(string: "https://mdblist.com/lists/snoak/imdb-top-250-\(tv ? "shows" : "movies")/json")
            } else {
                provider = .unsupported
                name = "IMDb"
                help = "Paste a public IMDb list or watchlist link."
            }
        } else if on("letterboxd.com") {
            let own = ["film", "films", "list", "lists", "members", "journal", "search", "about", "settings", "sign-in"]
            if let member = parts.first, !own.contains(member.lowercased()), parts.count == 1 || ["rss", "diary", "activity"].contains(parts[1]) {
                provider = .feed
                name = "\(member)’s Letterboxd diary"
                fetchURL = URL(string: "https://letterboxd.com/\(member)/rss/")
            } else {
                provider = .unsupported
                name = "Letterboxd"
                help = "Letterboxd only publishes a member’s latest diary entries, at letterboxd.com/their-name. For a whole list, export it from Letterboxd and import the file here, or copy it to MDBList."
                exportPage = url
            }
        } else if host == "rss.plex.tv" {
            provider = .feed
            name = "Plex watchlist"
            fetchURL = url
        } else {
            provider = ["rss", "xml", "atom"].contains(url.pathExtension.lowercased()) || ["rss", "feed"].contains(parts.last?.lowercased()) ? .feed : .json
            fetchURL = url
            let last = url.deletingPathExtension().lastPathComponent
            name = last.isEmpty || last == "/" ? host : pretty(last)
        }
    }
}

// MARK: - Parsing

public enum ListParser {
    /// Reads MDBList, Trakt, TMDB, Radarr and Sonarr formats, RSS and Atom feeds, and the CSV files
    /// IMDb and Letterboxd export. Anything else is scanned for IMDb ids.
    public static func parse(_ data: Data) -> [ListEntry] {
        if let json = try? JSONSerialization.jsonObject(with: data) { return rows(json).compactMap(entry) }
        let text = String(decoding: data, as: UTF8.self)
        for read in [FeedParser.entries, CSVParser.entries] {
            let entries = read(text)
            if !entries.isEmpty { return entries }
        }
        var seen = Set<String>()
        return text.matches(of: /tt\d{7,9}/).map { String($0.output) }.filter { seen.insert($0).inserted }.map { ListEntry(imdb: $0) }
    }

    static func rows(_ json: Any) -> [[String: Any]] {
        if let list = json as? [[String: Any]] { return list }
        guard let object = json as? [String: Any] else { return [] }
        // MDBList's API splits by kind; the others use a single array.
        let keys = ["movies", "shows", "items", "results", "parts", "titles"]
        return keys.flatMap { (object[$0] as? [[String: Any]]) ?? [] }
    }

    static func entry(_ row: [String: Any]) -> ListEntry? {
        var body = row
        var kind = kind(row["mediatype"] ?? row["media_type"] ?? row["type"])
        if let movie = row["movie"] as? [String: Any] { body = movie; kind = .movie }
        else if let show = row["show"] as? [String: Any] { body = show; kind = .show }
        let ids = body["ids"] as? [String: Any] ?? [:]

        func text(_ keys: String...) -> String? { keys.lazy.compactMap { body[$0] as? String }.first { !$0.isEmpty } }
        func number(_ keys: String...) -> Int? {
            for key in keys {
                if let n = (body[key] as? NSNumber)?.intValue ?? (body[key] as? String).flatMap({ Int($0) }), n > 0 { return n }
            }
            return nil
        }
        var entry = ListEntry(
            imdb: (ids["imdb"] as? String) ?? text("imdb_id", "imdbId", "imdb"),
            tmdb: (ids["tmdb"] as? NSNumber)?.intValue ?? number("tmdb_id", "tmdbId", "tmdb"),
            tvdb: (ids["tvdb"] as? NSNumber)?.intValue ?? number("tvdb_id", "tvdbId", "tvdbid", "tvdb"),
            title: text("title", "name"),
            year: number("year", "release_year", "releaseYear")
                ?? text("release_date", "first_air_date").flatMap { Int($0.prefix(4)) },
            kind: kind
        )
        // `id` is the TMDB id on MDBList and TMDB, but an internal row number on Radarr.
        let isMDBList = body["mediatype"] != nil
        let isTMDB = body["release_date"] != nil || body["first_air_date"] != nil
        if entry.tmdb == nil, isMDBList || isTMDB { entry.tmdb = number("id") }
        if entry.kind == nil {
            if body["first_air_date"] != nil { entry.kind = .show }
            else if body["release_date"] != nil { entry.kind = .movie }
            else if entry.tvdb != nil, entry.tmdb == nil, entry.imdb == nil { entry.kind = .show }
        }
        guard entry.imdb != nil || entry.tmdb != nil || entry.tvdb != nil || entry.title != nil else { return nil }
        return entry
    }

    private static func kind(_ value: Any?) -> MediaKind? {
        switch (value as? String)?.lowercased() {
        case "movie", "movies": .movie
        case "show", "shows", "tv", "series": .show
        default: nil
        }
    }
}

// MARK: - Fetching

public struct ListCredentials: Codable, Hashable, Sendable {
    public var traktClientID = ""
    public var tmdbKey = ""
    public var region = "US"
    public var radarrURL = ""
    public var radarrKey = ""
    public init() {}
}

public struct RadarrList: Hashable, Sendable, Identifiable {
    public var id: Int
    public var name: String
}

public struct ListFetcher: Sendable {
    public var credentials: ListCredentials
    public var session: URLSession

    public init(credentials: ListCredentials = .init(), session: URLSession = .shared) {
        self.credentials = credentials
        self.session = session
    }

    private func get(_ url: URL, headers: [String: String] = [:]) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 30)
        request.setValue("application/json, application/rss+xml, application/xml;q=0.9, */*;q=0.5", forHTTPHeaderField: "Accept")
        request.setValue("Foyer/0.1", forHTTPHeaderField: "User-Agent")
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        let label = url.host() ?? "That list"
        do { return try await HTTP.data(request, session: session, label: label) }
        catch FoyerError.unauthorized { throw FoyerError.list("\(label) rejected the key. Check it in Settings › Channels.") }
        catch FoyerError.http(404, _) { throw FoyerError.list("\(label) has no list at that address, or it's private.") }
    }

    public func entries(for list: ListLocation) async throws -> [ListEntry] {
        guard let url = list.fetchURL else { throw FoyerError.list(list.help ?? "That address isn't a list Foyer can read.") }
        switch list.provider {
        case .imdb: return try await IMDb.entries(for: url, session: session)
        case .mdblist, .json, .feed:
            let data = try await get(url).0, entries = ListParser.parse(data)
            if entries.isEmpty {
                throw FoyerError.list(FeedParser.isFeed(String(decoding: data, as: UTF8.self)) ? "That feed gives neither film ids nor years, so its titles can’t be matched to your library." : "No titles found at that address.")
            }
            return entries
        case .trakt: return try await trakt(url)
        case .tmdb:
            guard !credentials.tmdbKey.isEmpty else { throw FoyerError.list("TMDB lists need a free TMDB key. Add one in Settings › Channels.") }
            return try await tmdb(url, maxPages: 20)
        case .unsupported: throw FoyerError.list(list.help ?? "That site isn't supported.")
        }
    }

    private func trakt(_ url: URL) async throws -> [ListEntry] {
        guard !credentials.traktClientID.isEmpty else {
            throw FoyerError.list("Trakt needs a client ID. Add yours in Settings › Channels, or mirror the list on MDBList, which needs no key.")
        }
        let headers = ["trakt-api-version": "2", "trakt-api-key": credentials.traktClientID]
        var all: [ListEntry] = [], page = 1, pages = 1
        repeat {
            let (data, response) = try await get(url.adding([("page", String(page)), ("limit", "250")]), headers: headers)
            all += ListParser.parse(data)
            // Trending and popular run to thousands of pages; the first few hundred are plenty.
            pages = min(Int(response.value(forHTTPHeaderField: "X-Pagination-Page-Count") ?? "1") ?? 1, 8)
            page += 1
        } while page <= pages
        return all
    }

    private func tmdb(_ url: URL, query: [(String, String?)] = [], maxPages: Int) async throws -> [ListEntry] {
        // TMDB issues short v3 keys (query) and long v4 tokens (header). Accept either.
        let isToken = credentials.tmdbKey.count > 40
        let headers = isToken ? ["Authorization": "Bearer \(credentials.tmdbKey)"] : [:]
        let auth: [(String, String?)] = isToken ? [] : [("api_key", credentials.tmdbKey)]
        func load(_ page: Int) async throws -> ([ListEntry], Int) {
            let (data, _) = try await get(url.adding(query + auth + [("page", String(page))]), headers: headers)
            let total = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["total_pages"] as? Int
            return (ListParser.parse(data), total ?? 1)
        }
        let (first, total) = try await load(1)
        let last = min(total, maxPages)
        guard last > 1 else { return first }
        var pages = [1: first]
        for chunk in stride(from: 2, through: last, by: 8) {
            try await withThrowingTaskGroup(of: (Int, [ListEntry]).self) { group in
                for page in chunk...min(chunk + 7, last) { group.addTask { (page, try await load(page).0) } }
                for try await (page, entries) in group { pages[page] = entries }
            }
        }
        return pages.sorted { $0.key < $1.key }.flatMap(\.value)
    }

    /// Everything a streaming service carries in the user's region, most popular first.
    public func tmdbProvider(_ provider: Int) async throws -> [ListEntry] {
        guard !credentials.tmdbKey.isEmpty else { return [] }
        let query: [(String, String?)] = [("with_watch_providers", String(provider)), ("watch_region", credentials.region),
                                          ("with_watch_monetization_types", "flatrate"), ("sort_by", "popularity.desc")]
        async let movies = tmdb(URL(string: "https://api.themoviedb.org/3/discover/movie")!, query: query, maxPages: 100)
        async let shows = tmdb(URL(string: "https://api.themoviedb.org/3/discover/tv")!, query: query, maxPages: 100)
        return try await movies + shows
    }

    // MARK: Radarr

    private func radarr(_ path: String) async throws -> Data {
        let base = credentials.radarrURL, key = credentials.radarrKey
        guard !base.isEmpty, !key.isEmpty else { throw FoyerError.list("Add your Radarr address and API key in Settings › Channels.") }
        let trimmed = base.hasSuffix("/") ? String(base.dropLast()) : base
        guard let url = URL(string: "\(trimmed)/api/v3/\(path)"), url.host() != nil else { throw FoyerError.list("That Radarr address isn't valid.") }
        return try await get(url, headers: ["X-Api-Key": key]).0
    }

    /// The import lists set up in Radarr.
    public func radarrLists() async throws -> [RadarrList] {
        struct Row: Decodable { var id: Int; var name: String }
        let data = try await radarr("importlist")
        guard let rows = try? JSONDecoder().decode([Row].self, from: data) else { throw FoyerError.list("That address didn't answer like Radarr.") }
        return rows.map { RadarrList(id: $0.id, name: $0.name) }
    }

    public func radarrEntries(listID: Int) async throws -> [ListEntry] {
        let data = try await radarr("importlist/movie")
        let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
        return rows.filter { ($0["lists"] as? [Int])?.contains(listID) ?? false }.compactMap(ListParser.entry).map {
            var entry = $0
            entry.kind = .movie
            return entry
        }
    }
}
