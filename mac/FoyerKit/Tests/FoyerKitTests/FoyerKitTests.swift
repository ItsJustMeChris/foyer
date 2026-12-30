import Foundation
import Testing
@testable import FoyerKit

/// The same fixtures drive the web app's tests, so the two implementations can't drift.
enum Fixture {
    static func load(_ name: String) throws -> [String: Any] {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../shared/fixtures/\(name).json")
        return try JSONSerialization.jsonObject(with: Data(contentsOf: root)) as! [String: Any]
    }

    static func entry(_ row: [String: Any]) -> ListEntry {
        ListEntry(imdb: row["imdb"] as? String, tmdb: row["tmdb"] as? Int, tvdb: row["tvdb"] as? Int, title: row["title"] as? String,
                  year: row["year"] as? Int, kind: (row["kind"] as? String).flatMap(MediaKind.init(rawValue:)))
    }

    static func library() throws -> LibraryIndex {
        LibraryIndex((try load("matching")["library"] as! [[String: Any]]).map { row in
            MediaItem(ratingKey: row["ratingKey"] as! String, kind: MediaKind(rawValue: row["type"] as! String)!, title: row["title"] as! String,
                      year: row["year"] as? Int, studio: row["studio"] as? String, guids: (row["guids"] as! [String]).map(ExternalID.init))
        })
    }
}

@Test func matchingFixtures() throws {
    let index = try Fixture.library(), data = try Fixture.load("matching")
    for test in data["cases"] as! [[String: Any]] {
        let entries = (test["entries"] as! [[String: Any]]).map(Fixture.entry)
        #expect(index.match(entries).map(\.ratingKey) == test["expect"] as! [String], "\(test["name"]!)")
    }
    for test in data["studios"] as! [[String: Any]] {
        #expect(index.studios(test["names"] as! [String]).map(\.ratingKey) == test["expect"] as! [String])
    }
}

private func decode<T: Decodable>(_ type: T.Type, _ value: Any) throws -> T {
    try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value))
}

@Test func qualityLabels() throws {
    for test in try Fixture.load("copies")["quality"] as! [[String: Any]] {
        let quality = Quality(try decode(MediaVersion.self, test["media"]!), library: test["library"] as? String)
        #expect(quality.label == test["label"] as? String, "\(test["name"]!)")
    }
}

@Test func versionPreferences() throws {
    let order = try Fixture.load("copies")["order"] as! [String: Any]
    let copies = try (order["copies"] as! [[String: Any]]).map { ($0["id"] as! String, Quality(try decode(MediaVersion.self, $0["media"]!), library: $0["library"] as? String)) }
    for preference in VersionPreference.allCases {
        #expect(preference.sort(copies, by: \.1).map(\.0) == order[preference.rawValue] as! [String], "\(preference)")
        #expect(preference.sort(copies.reversed(), by: \.1).map(\.0) == order[preference.rawValue] as! [String], "\(preference), reversed")
    }
}

@Test func mergingCopies() throws {
    let data = try Fixture.load("copies")["merge"] as! [String: Any], sections = data["sections"] as! [String: String]
    let library = try decode([MediaItem].self, data["library"]!).map { $0.indexed(library: sections[$0.librarySectionID!]) }
    #expect(library.allSatisfy { $0.versions.isEmpty })
    func item(_ key: String) -> MediaItem { library.first { $0.ratingKey == key }! }

    let index = LibraryIndex(library, merging: .best)
    #expect(index.items.map(\.ratingKey) == data["titles"] as! [String])
    for (key, copies) in data["copies"] as! [String: [String]] {
        #expect(index.copies(of: item(key)).map(\.ratingKey) == copies)
        #expect(index[key]?.ratingKey == copies[0])
    }
    for (key, label) in data["quality"] as! [String: Any] { #expect(index.quality(of: item(key))?.label == label as? String) }
    let unique = data["unique"] as! [String: [String]], match = data["match"] as! [String: Any]
    #expect(index.unique(unique["of"]!.map(item)).map(\.ratingKey) == unique["expect"])
    #expect(index.match((match["entries"] as! [[String: Any]]).map(Fixture.entry)).map(\.ratingKey) == match["expect"] as! [String])

    // With merging off every copy is listed and speaks for itself.
    let apart = LibraryIndex(library)
    #expect(apart.items.count == library.count && apart["1"]?.ratingKey == "1")
    #expect(apart.quality(of: item("1"))?.label == "1080p" && apart.unique(library).count == library.count)
}

@Test func recentRowsBecomeOne() throws {
    func hub(_ id: String, _ type: String, _ keys: [Int]) throws -> Hub {
        try decode(Hub.self, ["hubIdentifier": id, "title": id, "key": "/\(id)", "Metadata": keys.map { ["ratingKey": "\(id)\($0)", "type": type, "title": "T", "guid": "plex://movie/\($0)", "addedAt": $0] }])
    }
    let rows = try [hub("movie.recentlyadded.1", "movie", [9, 3]), hub("movie.genre", "movie", [3]), hub("movie.recentlyadded.4", "movie", [9, 5]), hub("tv.recentlyadded.2", "show", [2])]
    let merged = Hub.merged(rows, unique: LibraryIndex([], merging: .best).unique)
    #expect(merged.map(\.title) == ["Recently added films", "movie.genre", "Recently added series"])
    #expect(merged[0].items.map(\.addedAt) == [9, 5, 3] && merged[0].keys.count == 2)
}

@Test func listFormats() throws {
    let data = try Fixture.load("lists")
    for test in data["cases"] as! [[String: Any]] {
        let parsed = ListParser.parse(try JSONSerialization.data(withJSONObject: test["body"]!))
        #expect(parsed == (test["expect"] as! [[String: Any]]).map(Fixture.entry), "\(test["name"]!)")
    }
    for test in data["text"] as! [[String: Any]] {
        #expect(ListParser.parse(Data((test["body"] as! String).utf8)).map(\.imdb) == test["expect"] as! [String])
    }
    for test in data["feeds"] as! [[String: Any]] {
        #expect(ListParser.parse(Data((test["body"] as! String).utf8)) == (test["expect"] as! [[String: Any]]).map(Fixture.entry), "\(test["name"]!)")
    }
    for test in data["urls"] as! [[String: Any]] {
        let location = try #require(ListLocation(test["url"] as! String))
        #expect(location.provider.rawValue == test["provider"] as! String, "\(test["url"]!)")
        #expect(location.fetchURL?.absoluteString == test["fetch"] as? String, "\(test["url"]!)")
        #expect((location.help != nil) == (location.provider == .unsupported))
    }
    #expect(ListLocation("not a url") == nil)
}

@Test func imdbCombinedFeed() throws {
    let fixture = try Fixture.load("lists")["imdb"] as! [String: Any]
    let titles = IMDb.titles(fixture["titles"] as! [[String: Any]])
    #expect(titles == (fixture["expect"] as! [[String: Any]]).map(Fixture.entry))
}

@Test func lenientDecoding() throws {
    let json = #"{"MediaContainer":{"size":2,"Metadata":[{"ratingKey":7,"type":"movie","title":"A","year":"1999","viewOffset":"60000","duration":120000,"Media":[{"id":"1","videoResolution":"4k","audioChannels":8,"audioCodec":"truehd","videoCodec":"hevc","Part":[{"id":3,"key":"/p","Stream":[{"id":1,"streamType":1,"DOVIPresent":true},{"id":2,"streamType":3,"codec":"pgs","selected":"1"}]}]}]},{"title":"no key"}]}}"#
    let items = try JSONDecoder().decode(MediaContainer.Envelope.self, from: Data(json.utf8)).MediaContainer.items
    #expect(items.count == 1)
    let item = try #require(items.first)
    #expect(item.ratingKey == "7" && item.year == 1999 && item.progress == 0.5)
    #expect(item.versions[0].summary == "4K · Dolby Vision · HEVC · TrueHD 7.1")
    #expect(item.versions[0].parts[0].streams(.subtitle)[0].isImageSubtitle)
    // The library cache round-trips through the same coding keys.
    #expect(try JSONDecoder().decode(MediaItem.self, from: JSONEncoder().encode(item)) == item)
}

@Test func presetsLoadAndRoundTrip() throws {
    #expect(ChannelPack.presets.count >= 8)
    let data = try JSONEncoder().encode(ChannelPack(channels: ChannelPack.presets))
    #expect(try JSONDecoder().decode(ChannelPack.self, from: data).channels == ChannelPack.presets)
    for case .list(let url) in ChannelPack.presets.flatMap(\.sources) { #expect(ListLocation(url)?.provider == .mdblist) }
}

@Test func channelResolution() async throws {
    let index = try Fixture.library()
    let channel = Channel(name: "Test", sources: [
        .studio(names: ["Netflix"]),
        .file(name: "films", entries: [ListEntry(tmdb: 354912, kind: .movie), ListEntry(tmdb: 275, kind: .movie), ListEntry(tmdb: 1, title: "Nope", kind: .movie)]),
        .file(name: "series", entries: [ListEntry(tmdb: 60622, kind: .show)]),
        .list(url: "https://letterboxd.com/x/list/y"),
    ])
    let result = await ChannelResolver(fetcher: ListFetcher(), collection: { _ in [] }).resolve(channel, in: index)
    #expect(result.ranked == ["4", "5", "6"])
    #expect(result.ratingKeys == ["4", "5", "6", "2"])
    #expect(result.missing.map(\.title) == ["Nope"])
    #expect(result.errors.count == 1)
}

@Test func urlsEscapePlusAndKeepExistingQueries() {
    let identity = ClientIdentity(clientID: "c", platformVersion: "26", deviceName: "Mac")
    let server = PlexServer(id: "m", name: "S", baseURL: URL(string: "http://localhost:1/")!, token: "t", isLocal: true, identity: identity)
    let url = server.url("/hubs/items?identifier=a", [("query", "a+b & c")], authenticated: true).absoluteString
    #expect(url == "http://localhost:1/hubs/items?identifier=a&query=a%2Bb%20%26%20c&X-Plex-Token=t")
    let pin = PlexTV.Pin(id: 1, code: "abc", authToken: nil)
    #expect(PlexTV(identity: identity).authURL(for: pin).absoluteString.hasPrefix("https://app.plex.tv/auth#?clientID=c&code=abc&context%5Bdevice%5D%5Bproduct%5D=Foyer"))
}

@Test func cacheServesStaleListsWhenASiteIsDown() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "foyer-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let url = "http://127.0.0.1:9/list.json" // Nothing listens on port 9.
    let cache = ListCache(file: file)
    await cache.store([ListEntry(tmdb: 354912, kind: .movie)], for: url)
    await cache.expire()
    let channel = Channel(name: "T", sources: [.list(url: url)])
    let resolver = ChannelResolver(fetcher: ListFetcher(), cache: ListCache(file: file), collection: { _ in [] })
    #expect(await resolver.resolve(channel, in: try Fixture.library()).ratingKeys == ["4"])
    let uncached = ChannelResolver(fetcher: ListFetcher(), collection: { _ in [] })
    #expect(await uncached.resolve(channel, in: try Fixture.library()).errors.count == 1)
}

@Test func browseRows() throws {
    let data = try Fixture.load("browse"), libraries = data["libraries"] as! [String: Any]
    for test in data["cases"] as! [[String: Any]] {
        let items = try decode([MediaItem].self, libraries[test["library"] as! String]!).map { $0.indexed(library: "") }
        let rows = BrowseRow.rows(items, day: test["day"] as! Int), want = test["rows"] as! [[String: Any]]
        #expect(rows.map(\.id) == want.map { $0["id"] as! String }, "\(test["name"]!)")
        #expect(rows.map(\.title) == want.map { $0["title"] as! String })
        #expect(rows.map { $0.items.map(\.ratingKey) } == want.map { $0["items"] as! [String] }, "\(test["name"]!)")
        #expect(rows.map(\.all.count) == want.map { $0["all"] as! Int })
    }
}

@Test func libraryShowsItsOwnCopies() throws {
    let copies = try decode([MediaItem].self, [["1", "1", "a"], ["2", "4", "a"], ["3", "1", "b"]].map { ["ratingKey": $0[0], "librarySectionID": $0[1], "guid": "plex://movie/\($0[2])", "type": "movie", "title": "T"] })
    #expect(LibraryIndex(copies, merging: .best).items(inSection: "1").map(\.ratingKey) == ["1", "3"])
    #expect(LibraryIndex(copies, merging: .best).items(inSection: "4").map(\.ratingKey) == ["2"])
    #expect(LibraryIndex(copies).items(inSection: "4").map(\.ratingKey) == ["2"])
}

@Test func unclosedTagsDontHang() {
    let clock = ContinuousClock()
    let time = clock.measure {
        _ = ListParser.parse(Data(("<rss>" + String(repeating: "<item><title><category>x", count: 20_000)).utf8))
        _ = ListParser.parse(Data(("<rss><item>" + String(repeating: "<title>x", count: 60_000)).utf8))
    }
    #expect(time < .seconds(10), "\(time)")
}
