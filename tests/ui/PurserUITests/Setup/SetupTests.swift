import AppKit
import XCTest

/// Setting up a new server, one-time codes and version messages, against a real empty Purser.
final class SetupTests: SetupUITestCase {
    /// By its identifier: its title says the date too.
    private var overview: XCUIElement { app.windows["main"] }
    private var sheet: XCUIElement { window.sheets.firstMatch }

    // MARK: Setup

    func testFromTheCodeToTheMainWindow() throws {
        let code = try setupCode()
        launch(.connect)
        trustServer()
        expect(step: "Welcome to Purser")
        XCTAssertTrue(element("connect.another").exists)

        // A wrong code: the server's words, and the secrets are gone from the fields.
        createAdministrator("WRNG-WRNG-WRNG-WRNG")
        wait("the refusal") { words("setup.problem").contains("That setup code is not right") }
        XCTAssertEqual(window.textFields["setup.code"].value as? String, "")
        XCTAssertEqual(window.secureTextFields["setup.password"].value as? String, "")
        XCTAssertEqual(window.textFields["setup.email"].value as? String, suite.email)
        XCTAssertFalse(element("setup.createAdmin").isEnabled)
        // Undo does not bring the code back.
        expectKeyboard(on: "setup.code")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(window.textFields["setup.code"].value as? String, "")
        createAdministrator(code.lowercased())

        // The browser cannot tell this server from another one, so it waits for the person.
        XCTAssertTrue(element("connect.unknownToBrowser").waitForExistence(timeout: 30))
        XCTAssertTrue(words("connect.unknownToBrowser").contains("do not go past it"))
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 3))
        XCTAssertTrue(element("connect.signIn").exists, "the browser opened by itself")
        XCTAssertEqual(try openSessions(), 0, "the setup's own session is still open")
        try signInOnceMore()

        // Nothing but a command confirms the key, and nothing else is open meanwhile.
        expect(step: "Record your encryption key")
        XCTAssertFalse(overview.exists)
        expectDimmed()
        XCTAssertTrue(element("key.copy").waitForExistence(timeout: 20))
        XCTAssertFalse(element("setup.continue").isEnabled)
        element("key.copy").click()
        XCTAssertEqual(NSPasteboard.general.string(forType: .string)?.count, 44)
        element("key.stored").click()
        wait("Continue is ready") { element("setup.continue").isEnabled }
        key(.return)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        XCTAssertEqual(words("connect.heading"), "Record your encryption key")
        key(.return, .command)

        expect(step: "Connect your bank feed")
        expectKeyboard(on: "setup.token")
        type("not a token")
        key(.return)
        wait("the refusal") { words("setup.problem").contains("Setup token is not valid") }
        type(Data("https://purser.suite.test:8443/simplefin/claim".utf8).base64EncodedString())
        key(.return)

        expect(step: "Map discovered accounts")
        let map = window.buttons["setup.map.suite-checking"]
        XCTAssertTrue(map.waitForExistence(timeout: 20))
        XCTAssertTrue(window.buttons["setup.map.suite-savings"].exists)
        map.click()
        let save = sheet.buttons["Map Account"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        save.click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 20))
        XCTAssertTrue(map.waitForNonExistence(timeout: 20))
        element("setup.continue").click()

        expect(step: "Import history (optional)")
        for step in [
            "Create admin, done", "Record encryption key, done", "Connect bank feed, done",
            "Map accounts, done", "Import history, current step", "Connect agent",
        ] {
            let said = NSPredicate(format: "value == %@ OR label == %@", step, step)
            XCTAssertTrue(window.staticTexts.matching(said).firstMatch.exists, "not said: \(step)")
        }
        XCTAssertTrue(element("setup.skip").exists)
        element("setup.import").click()
        let importing = app.windows["Import"]
        XCTAssertTrue(importing.waitForExistence(timeout: 10))
        // It asks for the file at once, over which the window cannot be closed.
        XCTAssertTrue(importing.sheets.firstMatch.waitForExistence(timeout: 10))
        key(.escape)
        XCTAssertTrue(importing.sheets.firstMatch.waitForNonExistence(timeout: 5))
        importing.buttons[XCUIIdentifierCloseWindow].click()
        XCTAssertTrue(importing.waitForNonExistence(timeout: 5))
        XCTAssertTrue(element("setup.continue").waitForExistence(timeout: 10))
        element("setup.continue").click()

        expect(step: "Connect your AI agent")
        element("setup.createToken").click()
        let create = sheet.buttons["Create Token"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        XCTAssertEqual(sheet.textFields["token.name"].value as? String, "agent")
        create.click()
        let done = sheet.buttons["token.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 20))
        // The same client steps as in Settings.
        element("token.client").click()
        app.menuItems["Meta Muse"].click()
        let message = element("token.step.1")
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        let token = try XCTUnwrap(element("token.value").value as? String)
        XCTAssertFalse((message.value as? String ?? token).contains(token))
        XCTAssertTrue(element("token.pasted").exists, "what pasting the token does")
        done.click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        wait("Finish") { element("setup.continue").exists }
        element("setup.continue").click()
        XCTAssertTrue(overview.waitForExistence(timeout: 30))
        XCTAssertTrue(window.waitForNonExistence(timeout: 10))
    }

    /// The Connect window stays open, and what it showed to the last person does not.
    func testSigningOutTakesTheNewTokenAway() throws {
        let code = try setupCode()
        launch(.connect)
        trustServer()
        expect(step: "Welcome to Purser")
        createAdministrator(code)
        try signInOnceMore()
        expect(step: "Record your encryption key")
        recordKey()
        expect(step: "Connect your bank feed")
        skip()
        expect(step: "Import history (optional)")
        skip()
        expect(step: "Connect your AI agent")
        element("setup.createToken").click()
        let create = sheet.buttons["Create Token"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        create.click()
        let value = element("token.value")
        XCTAssertTrue(value.waitForExistence(timeout: 20))

        app.menuBars.menuBarItems["Purser"].click()
        app.menuBars.menuItems["Sign Out"].click()
        let confirm = app.sheets.buttons["Sign Out"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.click()
        XCTAssertTrue(element("connect.signIn").waitForExistence(timeout: 20))
        XCTAssertTrue(value.waitForNonExistence(timeout: 5))
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        // The window underneath works again.
        element("connect.useCode").click()
        XCTAssertTrue(sheet.buttons["Set Password"].waitForExistence(timeout: 10))
    }

    /// Everything that needs a signed-in server waits for the setup.
    private func expectDimmed(line: UInt = #line) {
        for (menu, item) in [
            ("Purser", "Settings…"), ("File", "New Window"), ("File", "Import…"),
            ("Go", "Overview"),
        ] {
            let bar = app.menuBars.menuBarItems[menu]
            bar.click()
            XCTAssertFalse(bar.menuItems[item].isEnabled, "\(item) is not dimmed", line: line)
            key(.escape)
        }
    }

    func testQuittingAndResuming() throws {
        let code = try setupCode()
        launch(.connect)
        trustServer()
        expect(step: "Welcome to Purser")
        createAdministrator(code)
        try signInOnceMore()
        expect(step: "Record your encryption key")

        relaunch()
        expect(step: "Record your encryption key")
        XCTAssertFalse(overview.exists)
        XCTAssertNotEqual(element("key.stored").value as? Int, 1)
        recordKey()
        expect(step: "Connect your bank feed")
        skip()
        expect(step: "Import history (optional)")

        relaunch()
        expect(step: "Import history (optional)")
        XCTAssertFalse(overview.exists)
        // Closing the window is no way around it, and the Dock's icon brings it back.
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(window.waitForNonExistence(timeout: 5))
        XCTAssertFalse(overview.exists)
        app.menuBars.menuBarItems["Purser"].click()
        app.menuBars.menuItems["Connect to a Server…"].click()
        expect(step: "Import history (optional)")
        skip()
        expect(step: "Connect your AI agent")
        skip()
        XCTAssertTrue(overview.waitForExistence(timeout: 30))

        relaunch()
        XCTAssertTrue(overview.waitForExistence(timeout: 30))
        XCTAssertFalse(window.exists)
    }

    /// Each step and the one-time code without the pointer.
    func testFromTheKeyboardAlone() throws {
        let code = try setupCode()
        launch(.connect)
        submit(suite.link)
        XCTAssertTrue(question.buttons["connect.trust"].waitForExistence(timeout: 20))
        key(.tab)
        key(.tab)
        key(.return)
        expect(step: "Welcome to Purser")
        createAdministrator(code)
        try signInOnceMore()
        expect(step: "Record your encryption key")
        XCTAssertTrue(element("key.copy").waitForExistence(timeout: 20))
        tab(to: "key.copy")
        tab(to: "key.stored")
        key(.space)
        wait("Continue is ready") { element("setup.continue").isEnabled }
        key(.return, .command)
        expect(step: "Connect your bank feed")
        expectKeyboard(on: "setup.token")
        type(Data("https://purser.suite.test:8443/simplefin/claim".utf8).base64EncodedString())
        key(.return)
        expect(step: "Map discovered accounts")
        XCTAssertTrue(
            window.buttons["setup.map.suite-checking"].waitForExistence(timeout: 20))
        tab(to: "setup.accounts")
        key(.downArrow)
        // The account stays selected; Return is Continue all the same.
        key(.return, .command)
        XCTAssertTrue(sheet.buttons["Map Account"].waitForExistence(timeout: 10))
        key(.escape)
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        key(.return)
        expect(step: "Import history (optional)")
        tab(to: "setup.goBack")
        key(.space)
        expect(step: "Map discovered accounts")
        key(.return)
        expect(step: "Import history (optional)")
        tab(to: "setup.skip")
        key(.space)
        expect(step: "Connect your AI agent")
        tab(to: "setup.skip")
        key(.space)
        XCTAssertTrue(overview.waitForExistence(timeout: 30))
    }

    // MARK: One-time codes

    func testAnExpiredAndAGoodOneTimeCode() throws {
        var issued = try XCTUnwrap(newServer("person")["code"] as? String)
        launch(.connect)
        pair()
        XCTAssertFalse(element("setup.code").exists)
        tab(to: "connect.useCode")
        key(.space)
        let set = sheet.buttons["Set Password"]
        XCTAssertTrue(set.waitForExistence(timeout: 10))
        XCTAssertFalse(set.isEnabled)

        type(Self.member.email)
        key(.tab)
        type(issued)
        key(.tab)
        type(Self.member.password)
        key(.tab)
        type("another password")
        wait("the hint") { hint == "The two passwords are not the same." }
        XCTAssertFalse(set.isEnabled)
        type(Self.member.password)
        wait("Set Password is ready") { set.isEnabled }
        try newServer("expire")
        key(.return)
        wait("the refusal") {
            sheet.staticTexts.matching(
                NSPredicate(format: "value CONTAINS 'has expired' OR label CONTAINS 'has expired'")
            ).firstMatch.exists
        }
        XCTAssertEqual(sheet.textFields["reset.email"].value as? String, Self.member.email)
        XCTAssertEqual(sheet.textFields["reset.code"].value as? String, "")
        XCTAssertEqual(sheet.secureTextFields["reset.new"].value as? String, "")

        expectKeyboard(on: "reset.code")

        // Escape leaves nothing behind.
        key(.escape)
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        element("connect.useCode").click()
        XCTAssertTrue(set.waitForExistence(timeout: 10))
        XCTAssertEqual(sheet.textFields["reset.email"].value as? String, "")

        issued = try XCTUnwrap(newServer("person")["code"] as? String)
        type(Self.member.email)
        for text in [issued.lowercased(), Self.member.password, Self.member.password] {
            key(.tab)
            type(text)
        }
        wait("Set Password is ready") { set.isEnabled }
        key(.return)
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 20))
        XCTAssertTrue(element("connect.notice").waitForExistence(timeout: 5))
        XCTAssertEqual(try openSessions(), 0, "the code's own session is still open")

        // The person signs in as usual, and a member has no setup to finish.
        element("connect.signIn").click()
        XCTAssertTrue(element("connect.copySignInLink").waitForExistence(timeout: 20))
        app.activate()
        element("connect.copySignInLink").click()
        wait("the sign-in link is copied") {
            NSPasteboard.general.string(forType: .string)?.contains("/oauth/authorize?") == true
        }
        let link = try XCTUnwrap(
            NSPasteboard.general.string(forType: .string).flatMap(URL.init(string:)))
        try server.completeSignIn(
            link, email: Self.member.email, password: Self.member.password)
        XCTAssertTrue(overview.waitForExistence(timeout: 30))
        XCTAssertTrue(window.waitForNonExistence(timeout: 10))
    }

    private var hint: String {
        let hint = sheet.staticTexts["reset.hint"]
        return hint.exists ? hint.value as? String ?? hint.label : ""
    }

    // MARK: Versions

    func testAServerThatIsTooNewOrTooOld() throws {
        try newServer("person")
        try say(version: "2099.2.0", oldest: "2099.1.0")
        launch(.connect)
        submit(suite.link)
        expect(problem: "Update Purser for Mac to 2099.2.0")
        XCTAssertTrue(element("version.server").exists)
        XCTAssertTrue(element("version.downloads").isEnabled)
        XCTAssertFalse(question.exists)

        try say(version: "2020.1.0", oldest: "2020.1.0")
        key(.return)
        expect(problem: "Update Purser on the server to")
        XCTAssertFalse(element("version.downloads").exists)

        // A newer server that still accepts this app is no error.
        try say(version: "2099.2.0")
        key(.return)
        XCTAssertTrue(question.buttons["connect.trust"].waitForExistence(timeout: 20))
        key(.escape)
    }

    func testAVersionMessageSignsNobodyOut() throws {
        try newServer("person")
        launch(.signedIn)
        XCTAssertTrue(overview.waitForExistence(timeout: 30))
        app.terminate()

        try say(version: "2099.2.0", oldest: "2099.1.0")
        app.launchEnvironment["PURSER_TEST_REFRESH_TOKEN"] = try server.refreshToken()
        app.launch()
        expect(problem: "Update Purser for Mac to 2099.2.0")
        XCTAssertTrue(app.menuBars.menuBarItems["Purser"].exists)
        try say()
        element("connect.tryAgain").click()
        XCTAssertTrue(window.waitForNonExistence(timeout: 20))
        XCTAssertTrue(overview.waitForExistence(timeout: 20))
    }
}
