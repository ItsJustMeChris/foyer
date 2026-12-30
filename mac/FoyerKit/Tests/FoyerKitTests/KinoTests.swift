import Foundation
import Testing
@testable import FoyerKit

private final class KinoStub: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            guard let url = request.url, url.host == "api.service-kp.com" else { throw KinoError.invalid }
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let data = try Fixture.load("kino")
            let result: [String: Any]
            switch url.path {
            case "/oauth2/device":
                guard request.httpMethod == "POST", query.isEmpty else { throw KinoError.invalid }
                var body = request.httpBody ?? Data()
                if let stream = request.httpBodyStream {
                    stream.open()
                    defer { stream.close() }
                    var bytes = [UInt8](repeating: 0, count: 1024)
                    let count = stream.read(&bytes, maxLength: bytes.count)
                    if count > 0 { body.append(contentsOf: bytes.prefix(count)) }
                }
                let payload = String(decoding: body, as: UTF8.self)
                guard payload.contains("client_secret=test%2Bsecret") else { throw KinoError.invalid }
                if payload.contains("grant_type=device_code") {
                    result = ["code":"internal", "user_code":"DISPLAY", "interval":1, "verification_uri":"https://example.com/", "expires_in":90]
                } else {
                    guard payload.contains("code=internal") else { throw KinoError.invalid }
                    result = ["access_token":"first", "refresh_token":"test-refresh", "expires_in":30]
                }
            case "/oauth2/token":
                result = ["access_token":"rotated", "refresh_token":"next", "expires_in":3600]
            default:
                guard query.contains(URLQueryItem(name: "access_token", value: "rotated")) else { throw KinoError.expired }
                switch url.path {
                case "/v1/items/42": result = ["item":data["film"]!]
                case "/v1/items/88": result = ["item":data["show"]!]
                case "/v1/items/media-links":
                    guard query.contains(URLQueryItem(name: "mid", value: "902")) else { throw KinoError.invalid }
                    result = data["links"] as! [String:Any]
                case "/v1/watching/marktime":
                    for (key,value) in ["time":"146","season":"1","video":"2","id":"88"] {
                        guard query.contains(URLQueryItem(name: key, value: value)) else { throw KinoError.invalid }
                    }
                    result = ["status":200]
                default: result = ["items":[data["film"]!,data["show"]!]]
                }
            }
            let body = try JSONSerialization.data(withJSONObject: result)
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}

@Test func kinoDeviceCatalogueAndPlayback() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [KinoStub.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let client = KinoClient(clientID: "fixture", secret: "test+secret", session: session)
    let device = try await client.start()
    #expect(device.userCode == "DISPLAY")
    #expect(device.activationURL.absoluteString == "https://kino.watch/device")
    try await client.approve(device)
    let provider: any MediaProvider = KinoProvider(client: client)
    #expect(provider.personal == nil)
    #expect(ProviderKind.allCases.filter(\.available) == [.plex, .kino])
    let movie = try await provider.item("kino-42")
    #expect(movie.guids.first?.id == "imdb://tt0012345")
    #expect(movie.title == "Orchard")
    #expect(movie.duration == 7200000)
    #expect(movie.viewOffset == 81000)
    #expect(movie.versions.count == 2)
    #expect(movie.versions.first?.parts.first?.key == "https://video.example/film.m3u8")
    #expect(try await provider.search("rain").map(\.title) == ["Films","Series"])
    let show = try await provider.item("kino-88")
    #expect(show.onDeck?.items.first?.ratingKey == "kino-88-s1-e2")
    #expect(try await provider.children("kino-88").compactMap(\.index) == [1,3])
    let episode = try await provider.item("kino-88-s1-e2")
    #expect(episode.viewOffset == 120000)
    let source = try await provider.playbackSource(for: episode, media: 0, part: 0, quality: .original)
    #expect(source.url.absoluteString == "https://video.example/episode.m3u8")
    #expect(try await provider.nextEpisode(after: episode)?.ratingKey == "kino-88-s3-e1")
    try await provider.reportTimeline(item: episode, state: .stopped, time: 146000, duration: 2100000, session: source.sessionID)

    let channel = Channel(name: "Fixture picks", sources: [
        .file(name: "picks.csv", entries: [
            ListEntry(title: "Orchard", year: 2021, kind: .movie),
            ListEntry(title: "After Rain", kind: .show)
        ])
    ])
    let resolved = await KinoChannelResolver(provider: KinoProvider(client: client), fetcher: ListFetcher()).resolve(channel)
    #expect(resolved.items.map(\.ratingKey) == ["kino-42", "kino-88"])
    #expect(resolved.contents.ranked == ["kino-42", "kino-88"])
}
