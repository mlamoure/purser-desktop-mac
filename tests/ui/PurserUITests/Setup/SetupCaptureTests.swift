import XCTest

/// A picture of each step, light and dark. `tests/ui/captures/setup.py` puts the web's beside them.
final class SetupCaptureTests: SetupUITestCase {
    func testEveryStep() throws {
        continueAfterFailure = true
        let code = try setupCode()
        launch(.connect)
        trustServer()
        expect(step: "Welcome to Purser")
        try picture("1-admin")
        createAdministrator("WRNG-WRNG-WRNG-WRNG")
        wait("the refusal") { words("setup.problem").contains("not right") }
        try picture("2-wrong-code")
        createAdministrator(code)
        try signInOnceMore()
        expect(step: "Record your encryption key")
        XCTAssertTrue(element("key.stored").waitForExistence(timeout: 20))
        try picture("3-key")
        recordKey()
        expect(step: "Connect your bank feed")
        try picture("4-feed")
        type(Data("https://purser.suite.test:8443/simplefin/claim".utf8).base64EncodedString())
        key(.return)
        expect(step: "Map discovered accounts")
        XCTAssertTrue(
            window.buttons["setup.map.suite-checking"].waitForExistence(timeout: 20))
        try picture("5-map")
        element("setup.continue").click()
        expect(step: "Import history (optional)")
        try picture("6-history")
        skip()
        expect(step: "Connect your AI agent")
        try picture("7-agent")
    }

    func testCodeAndVersions() throws {
        continueAfterFailure = true
        try newServer("person")
        launch(.connect)
        pair()
        try picture("8-sign-in")
        element("connect.useCode").click()
        XCTAssertTrue(question.buttons["Set Password"].waitForExistence(timeout: 10))
        try picture("9-one-time-code", of: question)
        key(.escape)
        try say(version: "2099.2.0", oldest: "2099.1.0")
        element("connect.signIn").click()
        expect(problem: "Update Purser for Mac to")
        try picture("10-app-too-old")
        try say(version: "2020.1.0", oldest: "2020.1.0")
        element("connect.tryAgain").click()
        expect(problem: "Update Purser on the server to")
        try picture("11-server-too-old")
    }

    private func picture(_ step: String, of shown: XCUIElement? = nil) throws {
        for (name, style) in [("light", XCUIDevice.Appearance.light), ("dark", .dark)] {
            setAppearance(style, of: window)
            let picture = XCTAttachment(screenshot: (shown ?? window).screenshot())
            picture.name = "setup-\(step)--\(name)"
            picture.lifetime = .keepAlways
            add(picture)
        }
        setAppearance(.light, of: window)
        checkAccessibility("setup-\(step)")
    }
}
