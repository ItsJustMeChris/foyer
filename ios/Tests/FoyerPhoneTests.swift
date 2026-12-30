import XCTest

/// Simulator only. Start both loopback servers in demo/ first.
@MainActor final class FoyerPhoneTests: XCTestCase {
    private let app = XCUIApplication()
    override func setUp() async throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The demo servers run on the simulator's loopback interface.")
        #endif
        continueAfterFailure = false
        app.launchArguments = ["--demo", "--live-demo", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["Details"].firstMatch.waitForExistence(timeout: 15))
    }

    func testNavigateFromHome() {
        app.buttons["Details"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Title actions"].waitForExistence(timeout: 6))
        app.navigationBars.buttons.firstMatch.tap()
        tab("Library")
        XCTAssertTrue(app.buttons["Playlists"].firstMatch.waitForExistence(timeout: 6))
        app.buttons["Playlists"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Playlists"].waitForExistence(timeout: 6))
        tab("Live TV")
        XCTAssertTrue(app.buttons["IPTV source"].waitForExistence(timeout: 8))
        app.buttons["Guide"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Groups"].firstMatch.waitForExistence(timeout: 6))
        tab("Channels")
        XCTAssertTrue(app.buttons["Manage channels"].waitForExistence(timeout: 8))
        tab("Search")
        let search = app.textFields["library-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        search.tap()
        search.typeText("Interstellar")
        let movie = app.buttons.matching(NSPredicate(format:"label CONTAINS[c] %@", "Interstellar")).firstMatch
        XCTAssertTrue(movie.waitForExistence(timeout: 10))
        movie.tap()
        XCTAssertTrue(app.buttons["Title actions"].waitForExistence(timeout: 6))
    }

    func testPlayAndClose() {
        app.buttons["Play"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Close player"].firstMatch.waitForExistence(timeout: 7))
        app.buttons["Close player"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Account and settings"].waitForExistence(timeout: 7))
        app.buttons["Account and settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 6))
    }

    private func tab(_ label: String) {
        let target = app.tabBars.buttons[label].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap()
    }
}
