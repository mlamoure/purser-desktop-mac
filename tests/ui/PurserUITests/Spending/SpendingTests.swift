import XCTest

/// Spending, found by what a person sees on it: its period, its accounts, its months, and the way
/// to a category's transactions and back.
final class SpendingTests: PurserUITestCase {
    func testThePeriodAndCustomDatesThatAreRefused() {
        open()
        period.click()
        app.menuItems["Last Month"].firstMatch.click()
        wait("November") { title.contains("November 2026") }
        choose(period: "This Month")
        wait("December") { title.contains("December 1 to 26, 2026") }
        XCTAssertFalse(dates("To").exists)
        choose(period: "Custom Dates")
        XCTAssertTrue(dates("To").waitForExistence(timeout: 10))
        let shown = housing.label
        // Into the month of the last day: 11, and before that 1, are before the first day.
        dates("To").coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).click()
        app.typeText("11\t")
        let refusal = text("The first day is after the last day.")
        XCTAssertTrue(refusal.waitForExistence(timeout: 10))
        // Nothing was read for them.
        XCTAssertTrue(title.contains("December 1 to 26, 2026"))
        XCTAssertEqual(housing.label, shown)
        dates("To").coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).click()
        app.typeText("12\t")
        wait("the dates are taken") { !refusal.exists }
        choose(period: "This Year")
        wait("the year") { title.contains("January 1 to December 26, 2026") }
        XCTAssertFalse(dates("To").exists)
    }

    func testAnAccountIsLeftOutAndItsTokenBringsItBack() {
        open()
        let shown = housing.label
        app.buttons["Filter"].firstMatch.click()
        let popover = app.popovers.firstMatch
        let account = popover.checkBoxes.matching(
            NSPredicate(format: "label == 'Everyday Checking' OR title == 'Everyday Checking'")
        ).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 10))
        account.click()
        app.typeKey(.escape, modifierFlags: [])
        wait("the popover is closed") { !popover.exists }
        let token = app.windows.firstMatch.buttons.matching(
            NSPredicate(format: "label CONTAINS 'Without Everyday Checking'")
        ).firstMatch
        XCTAssertTrue(token.waitForExistence(timeout: 10))
        wait("other figures") { !housing.exists || housing.label != shown }
        token.click()
        wait("the figures of every account") { housing.exists && housing.label == shown }
        XCTAssertFalse(token.exists)
    }

    /// Without the pointer once the table has the keyboard.
    func testACategoryOpensAndItsTransactionsLeadBack() {
        open()
        housing.click()
        app.typeKey(.rightArrow, modifierFlags: [])
        let interest = line("Mortgage interest, ")
        XCTAssertTrue(interest.waitForExistence(timeout: 10))
        XCTAssertTrue(line("Housing (not in a sub-category), ").exists)
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.downArrow, modifierFlags: [])
        wait("one is selected") { status.contains("1 selected") }
        app.typeKey(.return, modifierFlags: [])
        wait("its transactions") { isInFront("Transactions") }
        XCTAssertTrue(
            app.windows.firstMatch.buttons.matching(
                NSPredicate(format: "label CONTAINS 'Mortgage interest'")
            ).firstMatch.waitForExistence(timeout: 10))
        app.typeKey("[", modifierFlags: .command)
        wait("back") { isInFront("Spending") && status.contains("1 selected") }
        XCTAssertTrue(interest.waitForExistence(timeout: 10))
    }

    func testTheMonthsFromTheKeyboard() {
        open()
        // From the table back to the months: the chart is the last thing before it.
        housing.click()
        app.typeKey(.tab, modifierFlags: .shift)
        app.typeKey(.end, modifierFlags: [])
        wait("December is read") {
            chartValue.hasPrefix("December 2026. Spending, $6,685.61")
        }
        app.typeKey(.leftArrow, modifierFlags: [])
        wait("November is read") { chartValue.hasPrefix("November 2026. Spending, $") }
        app.typeKey(.return, modifierFlags: [])
        wait("November is opened") { title.contains("November 2026") }
        app.typeKey(.rightArrow, modifierFlags: [.command, .option])
        wait("the next period") { title.contains("December 1 to 26, 2026") }
        let categories = app.popUpButtons["spending.chartCategory"].firstMatch
        categories.click()
        app.menuItems["Housing"].firstMatch.click()
        wait("Housing by month") { chartValue.contains("Housing, $") }
    }

    func testViewsSearchAndTheMenuBar() throws {
        open()
        // Before the search field opens: a wide field moves other items into the overflow menu,
        // whose button the system leaves without a description.
        try auditNames()
        app.typeKey("]", modifierFlags: [.command, .shift])
        wait("the payees") { status.contains("payees") }
        XCTAssertTrue(line("No payee, ").exists || line(" than November, $").exists)
        let all = status
        app.typeKey("f", modifierFlags: .command)
        app.typeText("land")
        wait("fewer payees") { status != all }
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: [])
        wait("every payee") { status == all }
        app.typeKey("[", modifierFlags: [.command, .shift])
        wait("the categories") { status.contains("categories") }
        let view = app.menuBars.menuBarItems["View"]
        view.click()
        view.menuItems["Period"].firstMatch.hover()
        let quarter = view.menuItems["This Quarter"].firstMatch
        XCTAssertTrue(quarter.waitForExistence(timeout: 5))
        quarter.click()
        wait("the quarter") { title.contains("October 1 to December 26, 2026") }
        // Each row is its name, share, change and amount.
        XCTAssertNotNil(
            housing.label.range(
                of: #"^Housing, \d+%, .+, \$[\d,.]+$"#, options: .regularExpression),
            housing.label)
    }

    func testWithoutSpendingItLeadsToTransactions() {
        launch(.synthetic, page: "spending", scene: "empty")
        XCTAssertTrue(text("No categorized spending yet").waitForExistence(timeout: 20))
        app.buttons["Open Transactions"].firstMatch.click()
        wait("Transactions") { isInFront("Transactions") }
    }

    // MARK: Captures

    func testCapture() {
        launch(.signedIn, page: "spending")
        // The ledger of an ordinary run has other categories than the one of the captures, or none.
        wait("the page") { chart.exists || text("No categorized spending yet").exists }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        capture("spending")
    }

    func testCapturePayees() {
        open()
        app.typeKey("]", modifierFlags: [.command, .shift])
        wait("the payees") { status.contains("payees") }
        choose(period: "Custom Dates")
        XCTAssertTrue(dates("To").waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        capture("spending-payees")
    }

    func testCaptureEmpty() {
        launch(.synthetic, page: "spending", scene: "empty")
        XCTAssertTrue(text("No categorized spending yet").waitForExistence(timeout: 20))
        capture("spending-empty")
    }

    // MARK: Helpers

    private func open() {
        launch(.synthetic, page: "spending", environment: ["PURSER_SYNTHETIC_ROWS": "300"])
        XCTAssertTrue(housing.waitForExistence(timeout: 30))
        wait("the months") { chart.exists }
    }

    private var title: String { app.windows.firstMatch.title }
    private var period: XCUIElement { app.popUpButtons["spending.period"].firstMatch }
    private var status: String { app.staticTexts["table.status"].value as? String ?? "" }
    private var chart: XCUIElement {
        app.windows.firstMatch.descendants(matching: .any).matching(identifier: "chart").firstMatch
    }
    private var chartValue: String { chart.value as? String ?? "" }
    private var housing: XCUIElement { line("Housing, ") }

    private func choose(period name: String) {
        period.click()
        app.menuItems[name].firstMatch.click()
    }

    private func dates(_ label: String) -> XCUIElement {
        app.windows.firstMatch.datePickers[label].firstMatch
    }

    /// A row, by what VoiceOver says for it.
    private func line(_ words: String) -> XCUIElement {
        app.windows.firstMatch.descendants(matching: .cell).matching(
            NSPredicate(format: "label CONTAINS %@", words)
        ).firstMatch
    }

    private func text(_ words: String) -> XCUIElement {
        app.windows.firstMatch.descendants(matching: .any).matching(
            .words(words)
        ).firstMatch
    }

    private func wait(
        _ what: String, file: StaticString = #filePath, line: UInt = #line, until isTrue: () -> Bool
    ) {
        let end = Date(timeIntervalSinceNow: 15)
        while Date() < end {
            if isTrue() { return }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        }
        XCTAssertTrue(isTrue(), "\(what); “\(title)”, “\(status)”", file: file, line: line)
    }
}
