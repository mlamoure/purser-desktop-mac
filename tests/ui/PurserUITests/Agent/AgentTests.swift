import XCTest

/// Asking the agent and seeing what it did, by the keyboard and with VoiceOver's names. The app
/// plays the agent itself, except for the captures, which show the server's.
final class AgentTests: PurserUITestCase {
    private var window: XCUIElement { app.windows.firstMatch }
    /// What the synthetic agent does. Without it, it answers by itself.
    private let variable = "PURSER_SYNTHETIC_AGENT"

    func testNeverConnected() {
        launch(.synthetic, page: "overview", environment: [variable: "never"])
        expect(menu: "Ask About Selection…", enabled: false)
        expect(menu: "New Thread", enabled: false)
        app.typeKey("a", modifierFlags: [.command, .option])
        XCTAssertTrue(text("Connect your AI agent").waitForExistence(timeout: 10))
        XCTAssertTrue(text("Waiting for your agent…").exists)
        XCTAssertTrue(window.buttons["Create a Token…"].exists)
        NSPasteboard.general.clearContents()
        window.buttons["agent.copy"].click()
        wait("the instructions are copied") {
            NSPasteboard.general.string(forType: .string)?.contains("/agent-ui/socket") == true
        }

        window.buttons["agent.hide"].click()
        let alert = window.sheets.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts["Hide the agent tools for everyone?"].exists)
        alert.buttons["Hide Agent Tools"].click()
        XCTAssertTrue(element("agent.heading").waitForNonExistence(timeout: 10))
        expect(menu: "Requests", enabled: false)
        expect(menu: "Connect an Agent…", enabled: true)
    }

    func testAQuestionAFollowUpAndASuggestedChange() {
        launch(.synthetic, page: "overview")
        ask("Is anything unusual?", with: [.command, .shift])
        // The question's thread opens beside the page, and the keyboard stays where it was.
        XCTAssertTrue(text("Is anything unusual?").waitForExistence(timeout: 10))
        XCTAssertTrue(element("agent.suggestion").waitForExistence(timeout: 20))
        XCTAssertTrue(text("Nothing looks unusual.").exists)

        // A suggested change fills in the text and waits for the person.
        element("agent.suggestion").click()
        let composer = window.textViews["agent.composer"]
        XCTAssertEqual(composer.value as? String, "mark it reviewed")
        composer.typeKey("a", modifierFlags: .command)
        composer.typeText("And last month?")
        window.radioButtons["Ask"].firstMatch.click()
        composer.click()
        app.typeKey(.return, modifierFlags: .command)
        wait("the follow-up is sent") { (composer.value as? String ?? "").isEmpty }
        XCTAssertTrue(text("And last month?").waitForExistence(timeout: 10))
        wait("the follow-up is answered", seconds: 20) {
            self.window.buttons.matching(identifier: "agent.suggestion").count == 2
        }
    }

    func testAChangeAndWhatItChanged() {
        launch(.synthetic, page: "overview")
        ask("Mark the newest one reviewed", with: [.command, .shift, .option])
        XCTAssertTrue(
            text(beginning: "Working on your request").waitForExistence(timeout: 15))
        XCTAssertTrue(text("Request done · 1 changed").waitForExistence(timeout: 20))
        window.buttons["agent.changes"].click()
        let sheet = window.sheets.firstMatch
        XCTAssertTrue(sheet.staticTexts["Purser’s record"].waitForExistence(timeout: 10))
        XCTAssertTrue(
            sheet.descendants(matching: .any).matching(
                NSPredicate(format: "label BEGINSWITH 'Payee: before '")
            ).firstMatch.exists)
        XCTAssertTrue(
            sheet.staticTexts["To undo, edit the transaction back to its previous values."].exists)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        window.buttons["agent.dismiss"].click()
        XCTAssertTrue(text("Request done · 1 changed").waitForNonExistence(timeout: 5))
    }

    func testAwayWithAQueueThatIsClearedAndSentAgain() {
        launch(.synthetic, page: "overview", environment: [variable: "away"])
        ask("Is anything unusual?", with: [.command, .shift])
        XCTAssertTrue(text("Is anything unusual?").waitForExistence(timeout: 10))
        XCTAssertTrue(text(beginning: "Queued. Handed to it").exists)
        choose("Requests")
        XCTAssertTrue(element("agent.queue").waitForExistence(timeout: 5))
        XCTAssertTrue(text("Ledger Helper isn’t connected right now.").exists)
        window.buttons["agent.clear"].click()
        let alert = window.sheets.firstMatch
        XCTAssertTrue(alert.staticTexts["Clear 1 item?"].waitForExistence(timeout: 5))
        alert.buttons["Clear Queue"].click()
        XCTAssertTrue(element("agent.queue").waitForNonExistence(timeout: 10))
        // The list has the keyboard: the arrows choose, Return opens.
        choose("Requests")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(text("This request was cleared.").waitForExistence(timeout: 10))
        window.buttons["agent.resend"].click()
        XCTAssertTrue(text("This request was cleared.").waitForNonExistence(timeout: 10))
        XCTAssertTrue(text(beginning: "Queued. Handed to it").waitForExistence(timeout: 5))
    }

    func testAClosedQuestionKeepsItsWords() {
        launch(.synthetic, page: "overview", environment: [variable: "away"])
        XCTAssertTrue(element("sidebar").waitForExistence(timeout: 10))
        app.typeKey("a", modifierFlags: [.command, .shift])
        let field = app.textViews["ask.text"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Not connected. This waits in the queue."].exists)
        XCTAssertFalse(app.buttons["ask.send"].isEnabled)
        app.typeText("Is this usual?")
        XCTAssertTrue(app.buttons["ask.send"].isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        app.typeKey("a", modifierFlags: [.command, .shift])
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Is this usual?")
        // Another page has a question of its own.
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey("4", modifierFlags: .command)
        wait("Spending is in front") { self.isInFront("Spending") }
        app.typeKey("a", modifierFlags: [.command, .shift])
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "")
    }

    func testAnAnswerMovesNothing() {
        launch(.synthetic, page: "overview")
        let spending = window.outlines["sidebar"].staticTexts["Spending"].firstMatch
        XCTAssertTrue(spending.waitForExistence(timeout: 10))
        spending.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        wait("Spending is in front") { self.isInFront("Spending") }
        ask("Is anything unusual?", with: [.command, .shift])
        XCTAssertTrue(element("agent.suggestion").waitForExistence(timeout: 20))
        XCTAssertTrue(isInFront("Spending"))
        // The sidebar still has the keyboard, at the page it was on.
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(window(of: "Bills & income").waitForExistence(timeout: 5))
    }

    func testCaptureAsk() {
        launch(suite.capturing ? .signedIn : .synthetic, page: "accounts")
        XCTAssertTrue(window(of: "Accounts").waitForExistence(timeout: 15))
        wait("the agent is read", seconds: 15) {
            self.window.toolbars.buttons["Ask"].firstMatch.isEnabled
        }
        capture("agent-ask") {
            app.typeKey("a", modifierFlags: [.command, .shift])
            XCTAssertTrue(app.textViews["ask.text"].waitForExistence(timeout: 10))
            expectWholePopover()
        }
    }

    func testCaptureConversation() {
        // Only the server that captures run against has a request already answered.
        launch(suite.capturing ? .signedIn : .synthetic, page: "accounts")
        XCTAssertTrue(window(of: "Accounts").waitForExistence(timeout: 15))
        if !suite.capturing { ask("Is anything unusual?", with: [.command, .shift]) }
        choose("Requests")
        let request = window.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS 'Answered · Ask'")
        ).firstMatch
        XCTAssertTrue(request.waitForExistence(timeout: 15))
        request.click()
        XCTAssertTrue(element("agent.suggestion").waitForExistence(timeout: 10))
        capture("agent")
    }

    // MARK: Helpers

    /// Asks by the keyboard alone.
    private func ask(_ words: String, with keys: XCUIElement.KeyModifierFlags) {
        XCTAssertTrue(element("sidebar").waitForExistence(timeout: 10))
        app.typeKey("a", modifierFlags: keys)
        let field = app.textViews["ask.text"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        expectWholePopover()
        app.typeText(words)
        app.typeKey(.return, modifierFlags: .command)
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "the popover closes once it is sent")
    }

    /// Nothing in the popover is cut off at its edges.
    private func expectWholePopover(file: StaticString = #filePath, line: UInt = #line) {
        let popover = window.popovers.firstMatch
        for element in [app.textViews["ask.text"], app.buttons["ask.send"]] {
            wait("\(element) is inside the popover", file: file, line: line) {
                popover.frame.insetBy(dx: 20, dy: 20).contains(element.frame)
            }
        }
    }

    private func element(_ identifier: String) -> XCUIElement {
        window.descendants(matching: .any)[identifier].firstMatch
    }

    /// A heading is not one of the static texts.
    private func text(_ words: String) -> XCUIElement {
        window.descendants(matching: .any)[words].firstMatch
    }

    private func text(beginning words: String) -> XCUIElement {
        window.staticTexts.matching(
            .words(words, atStart: true)
        ).firstMatch
    }

    private func choose(_ title: String) {
        app.menuBars.menuBarItems["Agent"].click()
        app.menuBars.menuBarItems["Agent"].menuItems[title].click()
    }

    private func expect(
        menu title: String, enabled: Bool, file: StaticString = #filePath, line: UInt = #line
    ) {
        let menu = app.menuBars.menuBarItems["Agent"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10), file: file, line: line)
        menu.click()
        XCTAssertEqual(menu.menuItems[title].isEnabled, enabled, title, file: file, line: line)
        app.typeKey(.escape, modifierFlags: [])
    }

    private func wait(
        _ what: String, seconds: TimeInterval = 5, file: StaticString = #filePath,
        line: UInt = #line, until isTrue: () -> Bool
    ) {
        let end = Date(timeIntervalSinceNow: seconds)
        while !isTrue(), Date() < end {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
        XCTAssertTrue(isTrue(), what, file: file, line: line)
    }
}
