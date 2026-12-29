import AppKit
import XCTest

/// Connecting, signing in and signing out, against the synthetic server.
final class ConnectTests: ConnectUITestCase {
    /// What an earlier test on this machine paired with counts here, as it does for a person. The
    /// link is for a server that no test pairs with, so it is asked about either way.
    func testALinkStartsTheClosedApp() throws {
        launch(.connect).terminate()
        try openLink(otherServer)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
        XCTAssertTrue(question.buttons["connect.trust"].waitForExistence(timeout: 20))
        XCTAssertEqual(words("connect.question"), "Is this your Purser at 127.0.0.1:8443?")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))
    }

    func testFromALinkToSignedInAndOutAgain() throws {
        launch(.connect)
        submit(suite.link)
        let trust = question.buttons["connect.trust"]
        XCTAssertTrue(trust.waitForExistence(timeout: 20))
        XCTAssertEqual(words("connect.question"), "Is this your Purser at \(host)?")
        XCTAssertEqual(question.staticTexts["connect.address"].value as? String, host)
        XCTAssertEqual(
            question.staticTexts["connect.fingerprint"].value as? String, spoken(suite.link))

        // Return trusts nothing, and Escape goes back to the link.
        app.typeKey(.return, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(trust.waitForNonExistence(timeout: 5))
        XCTAssertEqual(window.textFields["connect.link"].value as? String, suite.link)

        // The rest without the pointer.
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(trust.waitForExistence(timeout: 20))
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(element("connect.signIn").waitForExistence(timeout: 10))
        XCTAssertEqual(words("connect.heading"), "Sign in to \(host)")
        expectKeyboard(on: "connect.deviceName")
        // Said before the browser opens, and still there beside it.
        XCTAssertTrue(words("connect.unknownToBrowser").contains("do not go past it"))
        XCTAssertTrue(element("connect.trustedAddress").isHittable)

        openBrowser()
        XCTAssertTrue(element("connect.unknownToBrowser").exists)
        let browser = XCUIApplication(bundleIdentifier: "com.apple.Safari")
        browser.activate()
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        try completeCopiedSignIn()
        expectSignedIn()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "stayed behind the browser")
        XCTAssertTrue(window.waitForNonExistence(timeout: 5))

        // An argument that names another server changes nothing.
        relaunch(with: [
            "-PairedServer", #"{address="https://127.0.0.1:9";trust=system;deviceName=x;}"#,
        ])
        expectSignedIn()
        XCTAssertFalse(window.exists)

        chooseSignOut()
        let ask = app.windows["main"].sheets.firstMatch
        XCTAssertTrue(ask.staticTexts["Sign out of \(host)?"].waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(ask.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.windows["main"].exists)
        chooseSignOut()
        ask.buttons["Sign Out"].click()
        XCTAssertTrue(element("connect.signIn").waitForExistence(timeout: 20))
        XCTAssertEqual(words("connect.heading"), "Sign in to \(host)")
        XCTAssertFalse(app.windows["main"].exists)
        XCTAssertFalse(element("connect.stillListed").exists, "the server was told")

        relaunch()
        XCTAssertTrue(element("connect.signIn").waitForExistence(timeout: 20))
    }

    func testRefusals() {
        launch(.connect)
        submit("http://purser.suite.test:8080")
        expect(problem: "never plain http://")
        submit(otherPin)
        expect(problem: "did not present the certificate authority in this link")
        XCTAssertFalse(question.exists)
        submit(suite.publicLink)
        expect(problem: "does not trust the certificate of purser-public.suite.test:8444")
        XCTAssertFalse(question.exists)
        // An address has no fingerprint, so the server's own authority is not trusted either.
        submit("https://\(host)")
        expect(problem: "does not trust the certificate of \(host)")
        XCTAssertFalse(question.exists || element("connect.signIn").exists)
    }

    func testACancelledSignInCanBeStartedAgain() throws {
        launch(.connect)
        pair()
        openBrowser()
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("connect.signIn").waitForExistence(timeout: 5))
        XCTAssertFalse(element("connect.problem").exists)
        // The address of the first try leads nowhere now.
        XCTAssertThrowsError(try completeCopiedSignIn())
        openBrowser()
        try completeCopiedSignIn()
        expectSignedIn()
    }

    /// The window was open before, for a server that was not trusted.
    func testARevokedDeviceHasTheKeyboardInAWindowThatWasClosed() throws {
        launch(.signedIn)
        expectSignedIn()
        try openLink(otherServer)
        XCTAssertTrue(question.buttons["connect.trust"].waitForExistence(timeout: 20))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(window.waitForNonExistence(timeout: 10))
        try revokeDevice()
        expect(problem: "You were signed out of \(host)")
        expectKeyboard(on: "connect.deviceName")
    }

    func testARevokedDeviceSignsInAgain() throws {
        launch(.signedIn)
        expectSignedIn()
        try revokeDevice()
        expect(problem: "You were signed out of \(host)")
        expectKeyboard(on: "connect.deviceName")
        openBrowser()
        try completeCopiedSignIn()
        // This start keeps its sign-in in memory only, and the window says so.
        XCTAssertTrue(element("connect.memoryOnly").waitForExistence(timeout: 20))
        XCTAssertTrue(words("connect.memoryOnly").contains("after Purser quits"))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(window.waitForNonExistence(timeout: 5))
        expectSignedIn()
    }

    func testAChangedIdentityIsNeverAccepted() throws {
        // Paired with another authority than the server presents. The server's own swap would also
        // reach the other test machine.
        launch(.signedIn)
        app.launchEnvironment["PURSER_TEST_LINK"] = otherPin
        app.launch()
        expect(problem: "did not present the certificate authority this app is paired with")
        XCTAssertEqual(element("connect.pinned").value as? String, spoken(otherPin))
        XCTAssertEqual(element("connect.presented").value as? String, spoken(suite.link))
        // After a reinstall nobody can sign in on the web to get a link there.
        expect(problem: "run “purser admin connect-link”")
        expectKeyboard(on: "connect.tryAgain")
        // Return is Try Again, which changes nothing.
        app.typeKey(.return, modifierFlags: [])
        expect(problem: "did not present the certificate authority this app is paired with")
        // Nor does the right link, until the person re-pairs.
        try openLink(suite.link)
        expect(problem: "did not present the certificate authority")
        XCTAssertFalse(question.exists)
        element("connect.rePair").click()
        pair()
    }

    func testLinksWhileSignedIn() throws {
        launch(.signedIn)
        expectSignedIn()
        // For the same server: nothing to ask.
        try openLink(suite.link)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
        XCTAssertFalse(window.exists)
        XCTAssertEqual(app.state, .runningForeground)

        // For another one: asked first, and Cancel changes nothing.
        try openLink(otherServer)
        let trust = question.buttons["connect.trust"]
        XCTAssertTrue(trust.waitForExistence(timeout: 20))
        XCTAssertEqual(words("connect.question"), "Is this your Purser at 127.0.0.1:8443?")
        XCTAssertTrue(
            question.staticTexts.matching(
                NSPredicate(format: "value BEGINSWITH %@", "This Mac is connected to \(host).")
            ).firstMatch.exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(window.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.windows["main"].exists)

        // With another fingerprint: refused, and said.
        try openLink(otherPin)
        expect(problem: "names another certificate authority")
        XCTAssertFalse(question.exists)
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(window.waitForNonExistence(timeout: 5))

        // From the menu the window stays open to take a link.
        app.menuBars.menuBarItems["Purser"].click()
        app.menuBars.menuItems["Connect to a Server…"].click()
        XCTAssertTrue(window.textFields["connect.link"].waitForExistence(timeout: 5))
        XCTAssertTrue(words("connect.replaces").contains("signs this Mac out there"))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(window.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.windows["main"].exists)

        // Trusted, the other server takes this one's place.
        try openLink(otherServer)
        XCTAssertTrue(trust.waitForExistence(timeout: 20))
        trust.click()
        XCTAssertTrue(element("connect.signIn").waitForExistence(timeout: 10))
        XCTAssertEqual(words("connect.heading"), "Sign in to 127.0.0.1:8443")
        XCTAssertTrue(app.windows["main"].waitForNonExistence(timeout: 10))
    }

    /// The clipboard's link is offered, and reading it asks nothing of the person.
    func testTheClipboardIsOffered() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(suite.link, forType: .string)
        launch(.connect)
        let paste = element("connect.paste")
        XCTAssertTrue(paste.waitForExistence(timeout: 10))
        paste.click()
        wait("the link is in the field") {
            window.textFields["connect.link"].value as? String == suite.link
        }
    }

    // MARK: Helpers

    /// As a person starts it again: what is stored counts, and nothing else.
    private func relaunch(with arguments: [String] = []) {
        app.terminate()
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"] + arguments
        app.launchEnvironment["PURSER_TEST_UNPAIRED"] = nil
        app.launch()
    }

    private func chooseSignOut() {
        app.menuBars.menuBarItems["Purser"].click()
        app.menuBars.menuItems["Sign Out"].click()
    }
}
