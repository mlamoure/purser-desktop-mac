import XCTest

final class HoldingsTests: InvestmentsUITestCase {
    /// Without the pointer once the outline has the keyboard: an account folds, a holding opens to
    /// its lots, Return leads to its page and Back to its row.
    func testTheOutlineFromTheKeyboard() {
        openInvestments()
        row("Index Brokerage, ").click()
        XCTAssertTrue(row("EXCO, ").exists)
        app.typeKey(.downArrow, modifierFlags: [])
        wait("a holding is selected") { status.contains("1 selected") }
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey(.leftArrow, modifierFlags: [])
        wait("the account is folded") {
            outline.descendants(matching: .cell).matching(
                NSPredicate(format: "label BEGINSWITH 'EXTM, '")
            ).count == 1
        }
        app.typeKey(.rightArrow, modifierFlags: [])
        app.typeText("EXCO")
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(row("Jun 14, 2025").waitForExistence(timeout: 10))
        app.typeKey(.return, modifierFlags: [])
        wait("the holding") { isInFront("EXCO") }
        XCTAssertTrue(lots.waitForExistence(timeout: 10))
        app.typeKey("[", modifierFlags: .command)
        wait("back at its row") { isInFront("Investments") && status.contains("1 selected") }
        XCTAssertTrue(row("Jun 14, 2025").waitForExistence(timeout: 10))
    }

    func testGroupingColumnsAndPeriod() {
        openInvestments()
        let grouping = app.descendants(matching: .any)["holdings.grouping"].firstMatch
        for (choice, first) in [
            ("Holding", "EXAMPLE 2050 TRUST, "), ("Tax Type", "Tax-deferred, "),
            ("Asset Class", "US stocks, "), ("Account", "Brokerage, "),
        ] {
            choose(choice, of: grouping)
            wait(choice) { row(first).exists }
        }
        let columns = app.popUpButtons["holdings.columns"].firstMatch
        columns.click()
        // The View menu has views of these names.
        columns.menuItems["Performance"].firstMatch.click()
        wait("the period's figures") {
            row("EXCO, ").label.contains("gain in the period") && heading("Your return")
        }
        columns.click()
        columns.menuItems["Tax"].firstMatch.click()
        wait("the terms") { heading("Long-term") }
        choose("View", "Columns", "Long-term")
        wait("a choice of one's own") { columns.value as? String == "Custom" }
    }

    func testSearchScopeAndNames() throws {
        openInvestments()
        // Before the search field opens and moves other items into the overflow menu.
        try auditNames()
        // Each row is its level, name, value and gain.
        let words = row("EXCO, ").label
        XCTAssertTrue(words.contains("value $9,534.42"), words)
        XCTAssertTrue(words.contains("+$1,653.54"), words)
        app.popUpButtons["investments.scope"].firstMatch.click()
        app.menuItems["Retirement Accounts"].firstMatch.click()
        wait("two accounts") { !row("EXCO, ").exists && row("EXBD, ").exists }
        app.popUpButtons["investments.scope"].firstMatch.click()
        app.menuItems["All Accounts"].firstMatch.click()
        wait("every account") { row("EXCO, ").exists }
        app.typeKey("f", modifierFlags: .command)
        app.typeText("exco")
        wait("one holding") { !row("EXBD, ").exists && row("EXCO, ").exists }
        app.typeText("zz")
        wait("none") { text("No holding matches.").exists }
    }

    func testDetailsShowOnSpace() {
        openAccount(Self.ira)
        XCTAssertTrue(row("EXOL, ").waitForExistence(timeout: 10))
        row("EXOL, ").click()
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        wait("closed") { !app.popovers.firstMatch.exists }
    }

    // MARK: Positions entered in Purser

    func testAPositionIsAdded() {
        openAccount(Self.ira)
        XCTAssertTrue(row("EXIN, ").waitForExistence(timeout: 10))
        choose("Account", "Holdings", "Add Position…")
        XCTAssertTrue(field("symbol").waitForExistence(timeout: 5))
        XCTAssertFalse(sheet.buttons["Add Position"].isEnabled)
        app.typeText("EXBD")
        field("quantity").click()
        app.typeText("10")
        field("costBasis").click()
        app.typeText("470.00")
        sheet.buttons["Add Position"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        XCTAssertTrue(row("EXBD, ").waitForExistence(timeout: 10))
    }

    func testABuyAndASplitAreRecorded() {
        openAccount(Self.ira)
        let holding = row("EXIN, ")
        XCTAssertTrue(holding.waitForExistence(timeout: 10))
        holding.click()
        choose("Account", "Holdings", "Record Buy…")
        XCTAssertTrue(field("quantity").waitForExistence(timeout: 5))
        app.typeText("2.5\t66.0125\t1.25")
        sheet.buttons["Record Buy"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        wait("33 shares") { cell("33").exists }
        holding.click()
        choose("Account", "Holdings", "Record Split…")
        XCTAssertTrue(field("newShares").waitForExistence(timeout: 5))
        app.typeText("2\t1")
        sheet.buttons["Record Split"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        // The recorded split starts from 30.5 shares.
        wait("61 shares") { cell("61").exists }
    }

    /// A figure in the outline.
    private func cell(_ figure: String) -> XCUIElement {
        outline.staticTexts.matching(NSPredicate(format: "value == %@", figure)).firstMatch
    }

    private func heading(_ title: String) -> Bool {
        outline.buttons.matching(NSPredicate(format: "title == %@ OR label == %@", title, title))
            .firstMatch.exists
    }

    private func choose(_ title: String, of control: XCUIElement) {
        if control.elementType == .popUpButton {
            control.click()
            app.menuItems[title].firstMatch.click()
        } else {
            control.radioButtons[title].firstMatch.click()
        }
    }
}
