import XCTest

/// The harness itself: the app starts in the test machine, the server answers there, and a screen
/// can be captured. It checks nothing a page's own tests check.
final class SmokeTests: PurserUITestCase {
    func testTheAppOpensAWindow() {
        let app = launch(.synthetic)
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testTheServerSignsADeviceInAndObeysTheControls() throws {
        let token = try server.refreshToken()
        XCTAssertTrue(token.hasPrefix("purser_rt_"))
        try control(.agentWrite())
        try control(.dropSockets)
        try control(.swapAuthority)
        try control(.restoreAuthority)
        try control(.revoke(token))
    }

    func testCapture() {
        launch(.synthetic)
        capture("smoke")
    }
}
