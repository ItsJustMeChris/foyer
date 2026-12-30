import XCTest
import UIKit

/// Run against the local rolling HLS test signal (npm run iptv in demo/).
@MainActor final class LiveFullscreenTests: XCTestCase {
    func testFullScreenRoundTrip() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("This test uses the simulator's local IPTV provider.")
        #endif
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--live-demo", "--live-play", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let close = app.buttons["Close player"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 24))
        sleep(2)
        try checkPicture(y: 0.24)
        let enter = app.buttons["Fullscreen Button"].firstMatch
        if !enter.exists || !enter.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.24)).tap()
        }
        XCTAssertTrue(enter.waitForExistence(timeout: 5))
        enter.tap()
        sleep(3)
        try checkPicture(y: 0.5)
        let leave = app.buttons["Close Button"].firstMatch
        if !leave.exists || !leave.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)).tap()
        }
        XCTAssertTrue(leave.waitForExistence(timeout: 3))
        leave.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        sleep(1)
        try checkPicture(y: 0.24)
        close.tap()
        XCTAssertTrue(app.buttons["IPTV source"].firstMatch.waitForExistence(timeout: 6))
    }

    func testLandscapeAutomaticallyFillsScreen() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("This test uses the simulator's local IPTV provider.")
        #endif
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["--live-demo", "--live-play", "-AppleLanguages", "(en)"]
        app.launch()
        let close = app.buttons["Close player"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 20))
        sleep(2)
        try checkPicture(y: 0.24)
        for orientation in [UIDeviceOrientation.landscapeLeft, .landscapeRight] {
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            XCTAssertGreaterThan(app.frame.width, app.frame.height)
            sleep(3)
            try checkPicture(y: 0.5)
            try checkPicture(y: 0.81)
            XCUIDevice.shared.orientation = .portrait
            XCTAssertTrue(close.waitForExistence(timeout: 6))
            sleep(1)
            try checkPicture(y: 0.24)
        }
        close.tap()
        XCTAssertTrue(app.buttons["IPTV source"].firstMatch.waitForExistence(timeout: 6))
    }

    private func checkPicture(y: Double) throws {
        let image = XCUIScreen.main.screenshot()
        let evidence = XCTAttachment(screenshot: image)
        evidence.lifetime = .keepAlways
        add(evidence)
        let cg = try XCTUnwrap(image.image.cgImage)
        let rect = CGRect(x: 0.25 * Double(cg.width), y: y * Double(cg.height), width: 32, height: 32)
        let crop = try XCTUnwrap(cg.cropping(to: rect))
        var rgb = [UInt8](repeating: 0, count: 4)
        try rgb.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.interpolationQuality = .high
            context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        XCTAssertGreaterThan(rgb.prefix(3).max() ?? 0, 35, "The test signal disappeared")
    }
}
