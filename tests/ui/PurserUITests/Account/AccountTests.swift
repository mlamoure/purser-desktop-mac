import XCTest

/// The account page: its views, search, filters, the cleared mark and a linked row.
final class AccountTests: AccountUITestCase {
    func testEachViewHasItsRows() {
        open("Joint Checking")
        XCTAssertTrue(cell("Alder Studio Rentals").waitForExistence(timeout: 10))
        let all = status
        app.typeKey("]", modifierFlags: [.command, .shift])
        wait("Not Cleared") { status.hasPrefix("7 transactions") }
        XCTAssertTrue(text(containing: "7 transactions · ").exists)
        XCTAssertFalse(cell("Contoso Coffee").exists)
        app.typeKey("]", modifierFlags: [.command, .shift])
        XCTAssertTrue(cell("Birch Music School").waitForExistence(timeout: 10))
        app.typeKey("]", modifierFlags: [.command, .shift])
        wait("All Activity again") { status == all }
    }

    func testSearchSuggestsAndClears() {
        open("Joint Checking")
        wait("the rows") { !status.hasPrefix("0") && !status.isEmpty }
        let all = status
        app.typeKey("f", modifierFlags: .command)
        // On macOS 26 the first letter was lost when it came while the system's field was opening.
        let field = app.searchFields.firstMatch
        var width = 0.0
        wait("the field is open") {
            defer { width = field.exists ? field.frame.width : 0 }
            return field.exists && width > 100 && field.frame.width == width
        }
        app.typeText("cofee")
        let suggestion = app.buttons["Search for “coffee”"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 10))
        suggestion.click()
        XCTAssertTrue(cell("Contoso Coffee").waitForExistence(timeout: 10))
        XCTAssertFalse(cell("Fabrikam Fuel").exists)
        XCTAssertEqual(app.searchFields.firstMatch.value as? String, "coffee")
        app.typeKey("g", modifierFlags: .command)
        wait("the first is selected") { status.contains("1 selected · -$6.45") }
        app.typeKey("f", modifierFlags: .command)
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: [])
        wait("every row") { status.hasPrefix(all) }
    }

    /// Whoever knows what to look for types while the field is still opening.
    func testNothingTypedRightAfterFindIsLost() {
        var found: [String] = []
        // The first time in a window the field opens slowest.
        for _ in 1...3 {
            open("Joint Checking")
            wait("the rows") { !status.hasPrefix("0") && !status.isEmpty }
            let field = app.searchFields.firstMatch
            for _ in 1...2 {
                app.typeKey("f", modifierFlags: .command)
                app.typeText("coffee")
                wait("something is in the field") { field.exists && field.value as? String != "" }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
                found.append(field.value as? String ?? "")
                // Once empties the field, and once more closes it.
                app.typeKey(.escape, modifierFlags: [])
                app.typeKey(.escape, modifierFlags: [])
                wait("every row") { !status.hasPrefix("0") }
            }
        }
        XCTAssertEqual(found, Array(repeating: "coffee", count: 6))
    }

    func testAFilterIsAToken() {
        open("Joint Checking")
        wait("the rows") { !status.hasPrefix("0") && !status.isEmpty }
        let all = status
        app.menuBars.menuBarItems["View"].click()
        menu("View", "Show Voided").click()
        XCTAssertTrue(cell("Example Bank Notice").waitForExistence(timeout: 10))
        let token = app.windows.firstMatch.buttons.matching(
            NSPredicate(format: "label CONTAINS 'Voided'")
        ).firstMatch
        XCTAssertTrue(token.waitForExistence(timeout: 5))
        token.click()
        wait("no voided rows") { status == all }
        XCTAssertFalse(cell("Example Bank Notice").exists)
    }

    /// The answers are recorded from the server marking this row and taking the mark away again.
    func testTheMarkIsTakenAwayByMarkingAgain() {
        open("Joint Checking")
        let row = cell("Adventure Works Outfitters")
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.click()
        app.typeKey("c", modifierFlags: [.command, .control])
        XCTAssertTrue(line("Adventure Works Outfitters").waitForExistence(timeout: 5))
        app.menuBars.menuBarItems["Transaction"].click()
        XCTAssertTrue(menu("Transaction", "Mark as Not Cleared").waitForExistence(timeout: 10))
        app.typeKey(.escape, modifierFlags: [])
        undoIsDimmed()
        app.typeKey("c", modifierFlags: [.command, .control])
        // The menu names what the selected row would do now.
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
        app.menuBars.menuBarItems["Transaction"].click()
        XCTAssertTrue(menu("Transaction", "Mark as Cleared").waitForExistence(timeout: 10))
        app.typeKey(.escape, modifierFlags: [])
    }

    /// ⌘Z in the fields of a row: what was typed goes, and the row stays open.
    func testTypingInARowIsTakenBack() {
        open("Joint Checking")
        let row = cell("Wingtip Hardware")
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.click()
        app.typeKey(.return, modifierFlags: [])
        let memo = register.textFields["Memo"].firstMatch
        XCTAssertTrue(memo.waitForExistence(timeout: 5))
        let before = memo.value as? String
        memo.click()
        app.typeText("Paint")
        XCTAssertNotEqual(memo.value as? String, before)
        let undo = undoItem()
        XCTAssertTrue(undo.isEnabled && undo.title == "Undo Typing", undo.title)
        app.typeKey("z", modifierFlags: .command)
        wait("the memo from before") { memo.value as? String == before }
        app.typeKey("z", modifierFlags: [.command, .shift])
        wait("it is typed again") { memo.value as? String != before }
        app.typeKey(.escape, modifierFlags: [])
        wait("the row is closed") { !memo.exists }
        undoIsDimmed()
    }

    func testTypingInASheetIsTakenBack() {
        open("Joint Checking")
        app.menuBars.menuBarItems["Account"].click()
        menu("Account", "Rename…").click()
        let name = app.sheets.firstMatch.textFields["Name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        let before = name.value as? String
        name.click()
        app.typeText("Rainy")
        XCTAssertNotEqual(name.value as? String, before)
        app.typeKey("z", modifierFlags: .command)
        wait("the name from before") { name.value as? String == before }
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.sheets.firstMatch.waitForNonExistence(timeout: 5))
    }

    func testALinkedRowIsSelected() {
        // Voided, so the page has to show voided rows to have it.
        open("Joint Checking", row: "e736dbd8-8621-4f69-955d-d420ca80300a")
        wait("the row is selected") { status.contains("1 selected") }
        XCTAssertTrue(cell("Example Bank Notice").exists)
    }

    func testTheKeyboardAloneReachesTheHistoryAndTheBalances() {
        open("Joint Checking")
        XCTAssertTrue(cell("Alder Studio Rentals").waitForExistence(timeout: 10))
        cell("Alder Studio Rentals").click()
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(app.staticTexts["History"].waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey("i", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["History"].waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey("b", modifierFlags: [.command, .option])
        app.menuBars.menuBarItems["View"].click()
        XCTAssertTrue(menu("View", "Show Balance Chart").waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
    }

    func testEveryRowAndMarkHasItsWords() throws {
        open("Joint Checking")
        XCTAssertTrue(cell("Alder Studio Rentals").waitForExistence(timeout: 10))
        XCTAssertTrue(line("Alder Studio Rentals, ").exists, "a row reads as a sentence")
        let words = NSPredicate(
            format: "label CONTAINS 'In 30 days' OR value CONTAINS 'In 30 days'")
        XCTAssertTrue(
            app.staticTexts.matching(words).firstMatch.waitForExistence(timeout: 10),
            "the chart's figures")
        XCTAssertTrue(line("Not cleared: in Purser since").exists, "a mark says what it means")
        try auditNames()
    }
}

/// The page beside the web's, on the synthetic server.
final class AccountCaptureTests: AccountUITestCase {
    private func take(_ account: String, _ screen: String) {
        open(account, .signedIn)
        // The chart and the summary come after the table.
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 4))
        capture("account-\(screen)")
    }

    func testChecking() { take("Harbor Checking", "checking") }
    func testCard() { take("Harbor Card", "card") }
    /// It opens on its holdings, and its register is another view.
    func testBrokerage() {
        launch(.signedIn, page: "account:Index Brokerage")
        let holdings = app.windows.firstMatch.outlines.matching(
            NSPredicate(format: "identifier BEGINSWITH 'holdings.'")
        ).firstMatch
        XCTAssertTrue(holdings.waitForExistence(timeout: 20))
        app.menuBars.menuBarItems["View"].click()
        menu("View", "All Activity").click()
        XCTAssertTrue(register.waitForExistence(timeout: 20))
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 4))
        capture("account-brokerage")
    }
    /// The sidebar has no closed account; the Accounts page shows it when asked.
    func testClosed() {
        launch(.signedIn, page: "accounts")
        let accounts = app.windows.firstMatch.outlines["accounts"]
        XCTAssertTrue(accounts.waitForExistence(timeout: 20))
        app.menuBars.menuBarItems["View"].click()
        menu("View", "Show Closed Accounts").click()
        // An account's cell is found by what VoiceOver says for it.
        let row = accounts.cells.matching(NSPredicate(format: "label BEGINSWITH 'Old Savings, '"))
            .firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.doubleClick()
        XCTAssertTrue(register.waitForExistence(timeout: 20))
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 4))
        capture("account-closed")
    }
    func testEmpty() { take("New Checking", "empty") }
}
