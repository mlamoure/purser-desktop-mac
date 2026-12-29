import XCTest

/// The Settings panes of connections, categories, rules and prices.
final class SettingsDataTests: PurserUITestCase {
    /// Settings remembers its pane, also for the tests that follow.
    override func tearDown() async throws {
        if let app, app.state == .runningForeground, app.toolbars.buttons["General"].exists {
            app.toolbars.buttons["General"].click()
        }
        try await super.tearDown()
    }

    func testMappingAnAccount() {
        open("Connections")
        let visa = row("Example Rewards Visa")
        XCTAssertTrue(visa.waitForExistence(timeout: 10))
        XCTAssertTrue(visa.label.contains("not in Purser yet"), visa.label)
        XCTAssertFalse(window.buttons["Map…"].isEnabled, "nothing is selected")
        visa.click()
        wait("its details are read") { self.window.buttons["Map…"].isEnabled }
        window.buttons["Map…"].click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        // It starts from the server's proposal.
        XCTAssertEqual(sheet.textFields["Account name"].value as? String, "Example Rewards Visa")
        XCTAssertEqual(sheet.popUpButtons["Account type"].value as? String, "Credit card")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        wait("it is mapped") { !visa.label.contains("not in Purser yet") }
        XCTAssertFalse(window.buttons["Map…"].isEnabled)
    }

    func testTheScheduleAppliesWhenChanged() {
        open("Connections")
        see("every day at 6:30")
        XCTAssertTrue(window.datePickers["Time (GMT)"].exists)
        window.popUpButtons["Sync schedule"].click()
        app.menuItems["Every 6 hours"].click()
        see("every 6 hours")
        XCTAssertEqual(window.datePickers.count, 0, "only a daily sync has a time")

        let stale = window.textFields["Stale after, days"]
        stale.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("0\r")
        see("must be a whole number of days")
        app.typeKey("a", modifierFlags: .command)
        app.typeText("9\r")
        wait("saved") { !self.isSeen("must be a whole number of days") }
    }

    func testAddingRenamingAndDeletingACategory() {
        open("Categories")
        let expenses = row("Expenses")
        XCTAssertTrue(expenses.waitForExistence(timeout: 10))
        expenses.click()
        window.buttons["New Category"].click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertFalse(sheet.buttons["Create Category"].isEnabled, "it has no name yet")
        let name = sheet.textFields["Name"]
        name.click()
        name.typeText("Aardvarks")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row("Aardvarks").waitForExistence(timeout: 5))

        // It is selected, and Return edits it in place.
        app.typeKey(.return, modifierFlags: [])
        let field = outline.textFields["Name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.typeKey("a", modifierFlags: .command)
        app.typeText("Aardwolves\r")
        XCTAssertTrue(row("Aardwolves").waitForExistence(timeout: 5))
        undoIsDimmed()

        row("Aardwolves").click()
        app.typeKey(.delete, modifierFlags: .command)
        let delete = sheet.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.click()
        XCTAssertTrue(row("Aardwolves").waitForNonExistence(timeout: 5))

        // One in use is refused, and stays.
        row("Groceries").click()
        window.buttons["Delete Category"].click()
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.click()
        XCTAssertTrue(sheet.buttons["OK"].waitForExistence(timeout: 5))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(row("Groceries").exists)
    }

    func testActivatingARuleAsksWithItsCount() {
        open("Rules")
        window.radioButtons["Transfers"].click()
        let draft = outline.cells.matching(NSPredicate(format: "label CONTAINS 'draft'"))
            .firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 10))
        draft.click()
        window.buttons["Activate"].click()
        let link = sheet.buttons["Link 3 pairs and Activate"]
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        // Return is Cancel, because this cannot be taken back in one step.
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(draft.exists, "nothing was activated")
        window.buttons["Activate"].click()
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.click()
        XCTAssertTrue(draft.waitForNonExistence(timeout: 5))
        XCTAssertTrue(window.buttons["Pause"].isEnabled)
    }

    func testARefusedPriceKeyIsNotSaved() {
        open("Market Data")
        window.buttons["Change Stocks and funds…"].click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        let key = sheet.secureTextFields["API key, set"]
        key.click()
        key.typeText("bad-example-key")
        sheet.buttons["Save"].click()
        see("The key was not saved: the test failed", in: sheet)
        XCTAssertTrue(sheet.exists, "the sheet stays with what was typed")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        see("API key: set")
    }

    func testAnAIKeyIsClearedOnlyAfterAsking() {
        open("Categories")
        window.radioButtons["AI Categorization"].click()
        let change = window.buttons["Change Provider…"]
        XCTAssertTrue(change.waitForExistence(timeout: 10))
        change.click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        let provider = sheet.popUpButtons["Provider"]
        provider.click()
        app.menuItems["Anthropic"].click()
        let typed = sheet.secureTextFields["API key, not set"]
        XCTAssertTrue(typed.waitForExistence(timeout: 5))
        let empty = typed.value as? String
        typed.click()
        typed.typeText("example-key")
        XCTAssertNotEqual(typed.value as? String, empty)
        // What was typed for one provider does not go to another.
        provider.click()
        app.menuItems["Hosted OpenAI-compatible service"].click()
        wait("the key is gone") { typed.value as? String == empty }
        // Back where the settings are saved, or with a key again, it can be saved.
        see("Enter the key again for this address.", in: sheet)
        XCTAssertFalse(sheet.buttons["Save"].isEnabled)
        typed.click()
        typed.typeText("example-key")
        wait("it can be saved") { sheet.buttons["Save"].isEnabled }
        sheet.buttons["Save"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        see("API key: set")

        change.click()
        let saved = sheet.secureTextFields["API key, set"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        sheet.buttons["Clear Key…"].click()
        let act = window.buttons["Clear Key"]
        XCTAssertTrue(act.waitForExistence(timeout: 5))
        // Return is Cancel: it cannot be undone.
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(act.waitForNonExistence(timeout: 5))
        XCTAssertTrue(saved.exists)
        sheet.buttons["Clear Key…"].click()
        XCTAssertTrue(act.waitForExistence(timeout: 5))
        act.click()
        XCTAssertTrue(typed.waitForExistence(timeout: 5))
        see("Key cleared.", in: sheet)
    }

    func testAMembersView() {
        open("Connections", as: "member")
        XCTAssertTrue(row("Joint Checking").waitForExistence(timeout: 10))
        for button in ["Map…", "Ignore", "Add a SimpleFIN Connection", "Remove Connection"] {
            XCTAssertFalse(window.buttons[button].exists, button)
        }
        XCTAssertTrue(window.buttons["Sync Now"].exists)
        XCTAssertFalse(window.popUpButtons["Sync schedule"].exists)
        go("Categories")
        XCTAssertTrue(row("Expenses").waitForExistence(timeout: 10))
        XCTAssertFalse(window.radioButtons["AI Categorization"].exists)
        go("Rules")
        XCTAssertTrue(window.radioButtons["Transfers"].waitForExistence(timeout: 5))
        go("Market Data")
        see("Last run:")
        for button in ["Fetch Now", "Change Stocks and funds…", "Change Crypto…"] {
            XCTAssertFalse(window.buttons[button].exists, button)
        }
        XCTAssertFalse(window.radioButtons["Benchmarks"].exists)
    }

    /// Each pane without the pointer, and what VoiceOver finds in it.
    func testTheKeyboardAloneAndTheNames() throws {
        open("Connections")
        XCTAssertTrue(row("SimpleFIN").waitForExistence(timeout: 10))
        try auditNames()
        // The outline has the keyboard: type to select, Return opens the sheet, Escape leaves it.
        focusTheTable()
        app.typeText("Example Rew")
        wait("it is selected") { self.row("Example Rewards Visa").isSelected }
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.buttons["Map Account"].waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

        go("Categories")
        XCTAssertTrue(row("Expenses").waitForExistence(timeout: 10))
        try auditNames()
        focusTheTable()
        app.typeText("Groc")
        wait("it is selected") { self.row("Groceries").isSelected }
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(outline.textFields["Name"].waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(outline.textFields["Name"].waitForNonExistence(timeout: 5))
        window.radioButtons["AI Categorization"].click()
        see("What Purser Sends")
        try auditNames()

        go("Rules")
        window.radioButtons["Transfers"].click()
        XCTAssertTrue(outline.cells.firstMatch.waitForExistence(timeout: 5))
        try auditNames()
        focusTheTable()
        app.typeKey(.home, modifierFlags: [])
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.buttons["Save"].waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

        go("Market Data")
        see("Last run:")
        try auditNames()
        for part in ["Benchmarks", "Symbols"] {
            window.radioButtons[part].click()
            try auditNames()
        }
    }

    func testCaptureConnections() { shoot("Connections", "settings-connections") }
    func testCaptureCategories() { shoot("Categories", "settings-categories") }
    func testCaptureRules() { shoot("Rules", "settings-rules") }
    func testCaptureMarketData() { shoot("Market Data", "settings-market-data") }

    // MARK: Helpers

    private var window: XCUIElement { app.windows["settings"] }
    private var sheet: XCUIElement { window.sheets.firstMatch }
    /// The pane's own table, a plain one or an outline.
    private var outline: XCUIElement {
        window.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'settings.'")
        ).firstMatch
    }

    private func open(_ pane: String, as scene: String? = nil, _ start: StartMode = .synthetic) {
        launch(
            start, page: "overview", scene: scene)
        let sidebar = app.windows.firstMatch.outlines["sidebar"]
        XCTAssertTrue(sidebar.cells.firstMatch.waitForExistence(timeout: 20))
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        go(pane)
    }

    private func go(_ pane: String) {
        app.toolbars.buttons[pane].click()
        wait("\(pane) is in front") { self.window.title == pane }
    }

    private func row(_ name: String) -> XCUIElement {
        outline.cells.matching(
            NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ", ")
        ).firstMatch
    }

    private func focusTheTable() {
        outline.cells.firstMatch.click()
    }

    private func words(_ text: String, in place: XCUIElement) -> XCUIElement {
        place.descendants(matching: .any).matching(
            .words(text)
        ).firstMatch
    }

    private func isSeen(_ text: String) -> Bool { words(text, in: window).exists }

    private func see(
        _ text: String, in place: XCUIElement? = nil, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(
            words(text, in: place ?? window).waitForExistence(timeout: 10), text, file: file,
            line: line)
    }

    /// The pane on the synthetic server's data. The Settings window has one size, so its picture
    /// stands for both.
    private func shoot(_ pane: String, _ screen: String) {
        open(pane, .signedIn)
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
        for (appearance, style) in [("light", XCUIDevice.Appearance.light), ("dark", .dark)] {
            setAppearance(style, of: window)
            for size in ["default", "minimum"] {
                let picture = XCTAttachment(screenshot: window.screenshot())
                picture.name = "\(screen)--\(size)--\(appearance)"
                picture.lifetime = .keepAlways
                add(picture)
            }
            auditCapture(screen, appearance)
        }
        setAppearance(.light, of: window)
        if !suite.capturing { checkAccessibility(screen) }
    }

    private func wait(
        _ what: String, file: StaticString = #filePath, line: UInt = #line,
        until isTrue: () -> Bool
    ) {
        let end = Date(timeIntervalSinceNow: 10)
        while !isTrue() {
            if Date() > end { return XCTFail("not in time: \(what)", file: file, line: line) }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
    }
}
