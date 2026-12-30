import XCTest

/// The local demo's item 161 is a Matroska film with two audio tracks and SRT.
/// DEMO_NO_TRANSCODE=1 on the demo server makes server conversion fail explicitly.
@MainActor final class DirectPlaybackTests: XCTestCase {
    func testOriginalMatroskaDoesNotRequestPlexConversion() async throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("This test runs against a local simulator fixture.")
        #endif
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-play", "161", "-quality", "original", "-AppleLanguages", "(en)"]
        let before = try await counts()
        app.launch()
        let settings = app.buttons["Playback settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 18))
        let pause = app.buttons["Pause"].firstMatch
        if !pause.waitForExistence(timeout: 4) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.31, dy: 0.5)).tap()
        }
        XCTAssertTrue(pause.waitForExistence(timeout: 4))
        pause.tap()
        settings.tap()
        let path = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Direct play · mpv'")).firstMatch
        XCTAssertTrue(path.waitForExistence(timeout: 5))
        let after = try await counts()
        XCTAssertGreaterThan(after.partReads, before.partReads)
        XCTAssertEqual(after.decisions, before.decisions)
        XCTAssertEqual(after.transcodes, before.transcodes)
    }

    private struct Counts: Decodable {
        var partReads: Int
        var decisions: Int
        var transcodes: Int
    }

    private func counts() async throws -> Counts {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:32499/demo/playback-stats")!, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("demo", forHTTPHeaderField: "X-Plex-Token")
        let (data, _) = try await URLSession.shared.data(for: request)
        return try JSONDecoder().decode(Counts.self, from: data)
    }
}
