import Foundation
import Testing
@testable import FoyerKit

@Test func introLookupFixtures() throws {
    let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../shared/fixtures/intros.json")
    let cases = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
    func item(_ json: Any) throws -> MediaItem {
        try JSONDecoder().decode(MediaItem.self, from: JSONSerialization.data(withJSONObject: json))
    }
    for test in cases {
        let playing = try item(test["item"]!)
        let series = try test["series"].map(item)
        let lookup = IntroRequest(item: playing, series: series, duration: playing.duration)
        #expect(lookup?.url.query == test["query"] as? String, "\(test["name"]!)")
        if let lookup, let json = test["response"] {
            let markers = try lookup.markers(from: JSONSerialization.data(withJSONObject: json))
            #expect(markers.map { [$0.start, $0.end] } == test["expected"] as? [[Int]])
        }
    }
}

@Test func introPromptFollowsPositionAndPreservesCredits() {
    var item = MediaItem(ratingKey: "e", kind: .episode, title: "Pilot")
    let intro = Marker(type: "intro", start: 10_000, end: 40_000)
    let credits = Marker(type: "credits", start: 100_000, end: 145_000, isFinal: true)
    item.markers = [credits]
    func at(_ ms: Int) -> Marker? {
        item.activeMarker(at: ms, duration: 145_000, supplementalIntros: [intro])
    }
    #expect(at(9999) == nil)
    #expect(at(10_000) == intro)
    #expect(at(40_000) == nil)
    #expect(at(100_000) == credits)
    #expect(at(39_999) == intro)
    #expect(item.activeMarker(at: 30_000, duration: 35_000, supplementalIntros: [intro]) == nil)
    item.markers.append(intro)
    #expect(item.hasIntro)
    #expect(item.activeMarker(at: 10_000, duration: 145_000, supplementalIntros: []) == intro)
}
