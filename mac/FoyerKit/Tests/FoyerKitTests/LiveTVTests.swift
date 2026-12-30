import Foundation
import Testing
@testable import FoyerKit

private func account() -> LiveSource {
    var provider = LiveSource()
    provider.address = "https://tv.example:8080/sub/player_api.php"
    provider.username = "user+1"
    provider.password = "p& /?#"
    return provider
}

@Test func xtreamCatalogue30k() async throws {
    let count = 30_000
    let body = "[" + (1...count).map { i in
        let id = i.isMultiple(of: 2) ? "\"\(i)\"" : String(i)
        return #"{"stream_id":\#(id),"num":\#(100+i),"category_id":\#(1+i%2),"name":"Station \#(i)"}"#
    }.joined(separator: ",") + "]"
    let groups = Data(#"[{"category_id":"1","category_name":"Sports"},{"category_id":2,"category_name":"News"}]"#.utf8)
    let source = account()
    let stations = try LiveCatalogue.xtream(Data(body.utf8), categories: groups)
    let catalogue = try LiveCatalogue(stations: stations, source: source, guide: LiveGuide(source, session: .shared))
    #expect(catalogue.stations.count == count)
    #expect(catalogue.groups == ["News", "Sports"])
    #expect(try await catalogue.matching("SPORTS station 30100", group: nil, favourites: nil) == [count - 1])
    #expect(try await catalogue.matching("", group: "News", favourites: nil).count == count / 2)
    #expect(try await catalogue.matching("", group: nil, favourites: ["3","30000"]) == [2, count - 1])
    let last = try #require(stations.last)
    #expect(try source.stream(last).absoluteString == "https://tv.example:8080/sub/live/user%2B1/p%26%20%2F%3F%23/30000.m3u8")
    #expect(try source.stream(last, alternative: true).pathExtension == "ts")
    let endpoint = try source.endpoint("get_short_epg", station: last.id)
    #expect(endpoint.query?.contains("username=user%2B1&password=p%26%20%2F%3F%23") == true)
    #expect(endpoint.query?.contains("stream_id=30000") == true)
}

@Test func xtreamDataQuality() throws {
    let data = Data(#"[null,{"stream_id":42,"name":"HD"},{"stream_id":"42"},{"stream_id":false},{"stream_id":1,"name":"HD"},{"stream_id":"bad"}]"#.utf8)
    #expect(try LiveCatalogue.xtream(data, categories: nil).map(\.id) == ["42", "1"])
    let denied = Data(#"{"user_info":{"auth":0}}"#.utf8)
    #expect(throws: LiveError.account) { try LiveCatalogue.xtream(denied, categories: nil) }
    let programmes = LiveGuide.parse(Data(#"{"epg_listings":[{"title":"V2lsZCBOb3J0aA==","start_timestamp":"100","stop_timestamp":200},{"title":"Early birds","start_timestamp":10,"end_timestamp":"100"},{"title":"Bad entry","start_timestamp":"10","stop_timestamp":"1"}]}"#.utf8))
    #expect(programmes.map(\.title) == ["Early birds", "Wild North"])
    #expect(programmes.first?.start == Date(timeIntervalSince1970: 10))
}

@Test func m3uAndXMLTV() throws {
    let playlist = """
    #EXTM3U
    #EXTINF:-1 tvg-id="atlas" tvg-chno="101" group-title="Travel, Food",Atlas HD
    /streams/1.m3u8
    #EXTINF:-1,Local
    file:///unavailable
    """
    let source = account()
    let rows = try LiveCatalogue.playlist(Data(playlist.utf8), base: source.base())
    #expect(rows.count == 1)
    let first = try #require(rows.first)
    #expect(first.group == "Travel, Food")
    #expect(first.number == "101")
    #expect(first.name == "Atlas HD")
    #expect(try source.stream(first).absoluteString == "https://tv.example:8080/streams/1.m3u8")
    let xml = """
    <tv>
      <programme channel="atlas" start="19700101010000 +0100" stop="19700101020000 +0100"><title>Salt &amp; Sea</title></programme>
      <programme channel="other" start="19700101010000 +0100" stop="19700101020000 +0100"><title>Skip</title></programme>
    </tv>
    """
    let schedule = try LiveXMLTV.read(Data(xml.utf8), ids: ["atlas"], now: Date(timeIntervalSince1970: 60))
    #expect(schedule.count == 1)
    #expect(schedule["atlas"]?.first?.title == "Salt & Sea")
    #expect(schedule["atlas"]?.first?.start == Date(timeIntervalSince1970: 0))
}

/// Optional integration run with the local demo, e.g. FOYER_TV_PORT=32500 swift test.
@Test func liveProviderDemo() async throws {
    guard let port = ProcessInfo.processInfo.environment["FOYER_TV_PORT"].flatMap(UInt16.init) else { return }
    var source = LiveSource()
    source.address = "http://127.0.0.1:\(port)"
    source.username = "demo"
    source.password = "demo"
    let clock = ContinuousClock()
    let start = clock.now
    let catalog = try await LiveCatalogue.load(source)
    let imported = clock.now
    #expect(catalog.stations.count == 30_000)
    #expect(catalog.groups.count == 100)
    let result = try await catalog.matching("Last Horizon", group: nil, favourites: nil)
    print("Native Xtream import", start.duration(to: imported), "and search", imported.duration(to: clock.now))
    #expect(result == [29_999])
    let first = try #require(catalog.stations.first)
    let station = try #require(catalog.stations.last)
    let a = try await catalog.guide.programmes(for: station)
    let b = try await catalog.guide.programmes(for: station)
    #expect(a.count == 12 && a == b)
    let manifest = try await LiveNetwork.read(source.stream(first), maxMB: 1)
    #expect(String(decoding: manifest, as: UTF8.self).hasPrefix("#EXTM3U"))
    source.kind = .playlist
    source.guide = source.address + "/xmltv.php?username=demo&password=demo"
    source.address += "/get.php?username=demo&password=demo"
    let m3u = try await LiveCatalogue.load(source)
    #expect(m3u.stations.count == 30_000)
    let atlas = try #require(m3u.stations.first)
    #expect(try await m3u.guide.programmes(for: atlas).count == 3)
}

@Test func xtreamBatchBoundaries() async throws {
    // Cross two 256-entry boundaries. Embedded punctuation, Unicode and escaped
    // quotes must not create phantom records. Deduplication spans batches.
    let label = #"日本, [TV] "quoted" }, ]"#
    let entries: [[String: Any]] = (1...513).map { id in
        ["stream_id": id, "name": label, "category_ids": [1, 2], "unused": ["tags": ["},", "],[", "\\", "abc"]]]
    }
    let encoded = try JSONSerialization.data(withJSONObject: entries + [entries[0]])
    let data = Data([0xef, 0xbb, 0xbf, 0x20]) + encoded + Data("\r\n".utf8)
    let result = try LiveCatalogue.xtream(data, categories: nil)
    #expect(result.count == 513)
    #expect(result[256].name == label)
    #expect(result.last?.id == "513")
    #expect(result.last?.group == "Category 1")
    #expect(throws: LiveError.invalid) { try LiveCatalogue.xtream(encoded.dropLast(1), categories: nil) }
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try LiveCatalogue.xtream(data, categories: nil)
    }
    await #expect(throws: CancellationError.self) { _ = try await cancelled.value }
}

@Test func httpProviderKeepsSchemeAndPort() throws {
    var source = account()
    source.address = "http://tv.example:8282"
    let endpoint = try source.endpoint("get_live_streams")
    #expect(endpoint.scheme == "http")
    #expect(endpoint.port == 8282)
    #expect(endpoint.path == "/player_api.php")
    let rows = try LiveCatalogue.xtream(Data(#"[{"stream_id":9,"name":"Local"}]"#.utf8), categories: nil)
    let station = try #require(rows.first)
    for alternative in [true, false] {
        let stream = try source.stream(station, alternative: alternative)
        #expect(stream.scheme == "http")
        #expect(stream.port == 8282)
        #expect(stream.pathExtension == (alternative ? "ts" : "m3u8"))
    }
}

@Test func liveNetworkReportsTheActualFailure() {
    let blocked = LiveNetwork.failure(URLError(.appTransportSecurityRequiresSecureConnection))
    #expect(blocked == .httpBlocked)
    #expect(LiveNetwork.failure(URLError(.timedOut)) == .timedOut)
    #expect(LiveNetwork.failure(URLError(.cannotFindHost)) == .hostUnavailable)
    #expect(LiveNetwork.failure(URLError(.notConnectedToInternet)) == .offline)
    #expect(LiveNetwork.failure(URLError(.serverCertificateUntrusted)) == .tls)
    #expect(LiveNetwork.failure(URLError(.cannotConnectToHost)) == .network)
}

@Test func liveStationLabelsPreserveFeedIdentity() async throws {
    let groups = Data(#"[{"category_id":8,"category_name":"US| METRO ᴴᴰ/ᴿᴬᵂ ⁶⁰ᶠᵖˢ"}]"#.utf8)
    let raw = Data(#"""
    [
      {"stream_id":1,"category_id":8,"name":"##### METRO #####"},
      {"stream_id":2,"category_id":8,"name":"US: METRO NEWS. UHD"},
      {"stream_id":3,"category_id":8,"name":"US: METRO NET [MONTRÉAL QC] HD"},
      {"stream_id":4,"category_id":8,"name":"US: METRO NET [MONTRÉAL QC] HD"},
      {"stream_id":5,"category_id":8,"name":"US: METRO SPORTS 2 4K"}
    ]
    """#.utf8)
    let stations = try LiveCatalogue.xtream(raw, categories: groups)
    #expect(stations.map(\.id) == ["2", "3", "4", "5"])
    let source = account()
    let library = try LiveCatalogue(stations: stations, source: source, guide: LiveGuide(source, session: .shared))
    let section = try #require(library.sections.first)
    #expect(section.count == 4)
    #expect(section.title == "METRO")
    #expect(section.region == "US")
    #expect(section.quality == "HD/RAW 60fps")
    #expect(section.matches("raw us"))
    #expect(stations[0].displayName == "METRO NEWS")
    #expect(stations[0].quality == "UHD")
    #expect(stations[1].location == "MONTRÉAL QC")
    #expect(stations[1].quality == "HD")
    #expect(stations[1].displayName == "METRO NET")
    #expect(stations[3].displayName == "METRO SPORTS 2")
    #expect(try await library.matching("montreal metro", group: section.id, favourites: nil) == [1,2])
    #expect(try await library.matching("sports 4k", group: nil, favourites: ["5"]) == [3])
}

@Test func liveGroupingKeepsMarketsAndFavouritesSeparate() async throws {
    let data = Data(#"""
    [
      {"stream_id":1,"name":"US: METRO NEWS HD","category_id":"9"},
      {"stream_id":2,"name":"US: METRO NEWS 4K","category_id":"9"},
      {"stream_id":3,"name":"US: METRO NEWS [AUSTIN TX]","category_id":"9"},
      {"stream_id":4,"name":"US: METRO NEWS [DENVER CO]","category_id":"9"},
      {"stream_id":5,"name":"US: METRO NEWS HD","category_id":"10"}
    ]
    """#.utf8)
    let source = account()
    let tv = try LiveCatalogue(stations: LiveCatalogue.xtream(data, categories: nil), source: source, guide: LiveGuide(source, session: .shared))
    let rows = try await tv.directory(Array(tv.stations.indices))
    #expect(rows.rows == [0,2,3,4])
    #expect(rows.feeds[0] == [0,1])
    let filtered = try await tv.matching("metro", group: nil, favourites: ["2","3"])
    let saved = try await tv.directory(filtered)
    #expect(saved.rows == [1,2])
    #expect(saved.feeds.isEmpty)
}
