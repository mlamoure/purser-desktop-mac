import AppKit
import XCTest

/// A picture of every step, light and dark. The window has one size and no page of the web's
/// beside it, so `scripts/capture` does not apply: the pictures are in the run's result bundle.
final class ConnectCaptureTests: ConnectUITestCase {
    func testEveryStep() throws {
        // One finding of the audit does not cost the other pictures.
        continueAfterFailure = true
        NSPasteboard.general.clearContents()
        launch(.connect)
        XCTAssertTrue(window.textFields["connect.link"].waitForExistence(timeout: 10))
        picture("1-link")
        submit("http://purser.suite.test:8080")
        expect(problem: "never plain http://")
        picture("2-link-refused")
        submit(suite.link)
        let trust = question.buttons["connect.trust"]
        XCTAssertTrue(trust.waitForExistence(timeout: 20))
        app.typeKey(.tab, modifierFlags: [])
        picture("3-confirm")
        trust.click()
        XCTAssertTrue(element("connect.signIn").waitForExistence(timeout: 10))
        picture("4-sign-in")
        openBrowser()
        picture("5-waiting")
        app.terminate()

        // Paired and signed in to a server that does not answer.
        launch(.signedIn)
        expectSignedIn()
        let away = suite.link.replacingOccurrences(of: ":8443", with: ":9")
        app.launchEnvironment["PURSER_TEST_LINK"] = away
        app.launch()
        XCTAssertTrue(app.windows["main"].waitForExistence(timeout: 20))
        app.menuBars.menuBarItems["Purser"].click()
        app.menuBars.menuItems["Connect to a Server…"].click()
        expect(problem: "did not answer")
        picture("6-offline")
        app.launchEnvironment["PURSER_TEST_LINK"] = otherPin
        app.launch()
        expect(problem: "did not present")
        picture("7-identity-changed")

        launch(.signedIn)
        expectSignedIn()
        try openLink(otherServer)
        XCTAssertTrue(question.buttons["connect.trust"].waitForExistence(timeout: 20))
        picture("8-confirm-another")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(window.waitForNonExistence(timeout: 10))
        try revokeDevice()
        expect(problem: "You were signed out of")
        picture("9-signed-out")
        openBrowser()
        try completeCopiedSignIn()
        XCTAssertTrue(element("connect.memoryOnly").waitForExistence(timeout: 20))
        picture("10-memory-only")
        app.typeKey(.return, modifierFlags: [])
        expectSignedIn()
        app.menuBars.menuBarItems["Purser"].click()
        app.menuBars.menuItems["Sign Out"].click()
        XCTAssertTrue(
            app.windows["main"].sheets.firstMatch.waitForExistence(timeout: 5))
        picture("11-sign-out", of: app.windows["main"])
    }

    private func picture(_ step: String, of element: XCUIElement? = nil) {
        for (name, style) in [("light", XCUIDevice.Appearance.light), ("dark", .dark)] {
            setAppearance(style, of: element ?? window)
            let picture = XCTAttachment(screenshot: (element ?? window).screenshot())
            picture.name = "connect-\(step)--\(name)"
            picture.lifetime = .keepAlways
            add(picture)
        }
        setAppearance(.light, of: element ?? window)
        checkAccessibility("connect-\(step)")
    }
}
