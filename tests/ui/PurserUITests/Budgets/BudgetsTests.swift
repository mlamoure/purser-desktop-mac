import XCTest

/// Budgets: amounts changed in their cells, lines, and whole budgets, as a person does it.
final class BudgetsTests: PurserUITestCase {
    /// The two test machines share a server, and each deletes only its own budgets.
    private let prefix =
        "Suite Budget \(ProcessInfo.processInfo.operatingSystemVersion.majorVersion) "

    override func tearDown() async throws {
        if server != nil {
            try control(.named("budgets-cleanup", ["prefix": prefix]))
        }
        try await super.tearDown()
    }

    // MARK: Reading the page

    private var window: XCUIElement { app.windows.firstMatch }
    private var table: XCUIElement { app.outlines["budgets"] }
    private var sheet: XCUIElement { window.sheets.firstMatch }
    private var field: XCUIElement { table.textFields["budgets.amount"] }
    /// In the toolbar, or in the page where the toolbar has no room for it.
    private var choice: XCUIElement {
        window.descendants(matching: .any).matching(identifier: "budgets.choice").firstMatch
    }

    private func name(_ what: String) -> String {
        "\(prefix)\(what) \(Int.random(in: 1000...9999))"
    }

    private func cell(_ text: String) -> XCUIElement {
        table.staticTexts.matching(NSPredicate(format: "value == %@", text)).firstMatch
    }

    /// The lines that show every one of `texts`.
    private func rows(_ texts: String...) -> XCUIElementQuery {
        texts.reduce(table.outlineRows) {
            $0.containing(NSPredicate(format: "value == %@", $1))
        }
    }

    private func see(_ element: XCUIElement, _ what: String, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "no \(what)", line: line)
    }

    private func gone(_ element: XCUIElement, _ what: String, line: UInt = #line) {
        XCTAssertTrue(
            element.waitForNonExistence(timeout: 10), "\(what) is still there", line: line)
    }

    private func key(_ key: XCUIKeyboardKey, _ flags: XCUIElement.KeyModifierFlags = []) {
        app.typeKey(key, modifierFlags: flags)
    }

    /// File › Budget › `title`.
    private func choose(_ title: String, line: UInt = #line) {
        let file = app.menuBars.menuBarItems["File"]
        file.click()
        let budget = file.menuItems["Budget"]
        budget.click()
        let item = budget.menuItems[title]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "no \(title)", line: line)
        XCTAssertTrue(item.isEnabled, "\(title) is dimmed", line: line)
        item.click()
    }

    private func confirm(_ button: String, line: UInt = #line) {
        let button = sheet.buttons[button]
        see(button, "question", line: line)
        button.click()
        gone(sheet, "the question", line: line)
    }

    /// Types an amount over the one in the open cell.
    private func type(_ amount: String) {
        see(field, "field of the amount")
        app.typeKey("a", modifierFlags: .command)
        app.typeText(amount)
    }

    private static let month: String = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM"
        return format.string(from: Date())
    }()

    /// A budget of three monthly lines (housing, groceries and dining) that starts this month, so that a change writes over the
    /// amounts there are. Opened on the page.
    private func start(_ what: String) throws -> (name: String, id: String) {
        let budget = name(what)
        let made = try server.control(
            .named("budget", ["name": budget, "starts_on": "\(Self.month)-01"]))
        let id = try XCTUnwrap(made["id"] as? String)
        launch(.signedIn, page: "budgets?budget_id=\(id)")
        see(rows("Groceries", "$300.00").firstMatch, "the lines")
        return (budget, id)
    }

    /// The versions of every line, as the server has them.
    private func versions(_ id: String) throws -> NSArray {
        let detail = try server.control(.named("budget", ["id": id]))
        let lines = try XCTUnwrap(detail["lines"] as? [[String: Any]])
        return lines.map { [$0["category"], $0["versions"]] } as NSArray
    }

    // MARK: Amounts

    /// Three amounts with the keyboard alone, and the last one corrected by typing the old one.
    func testThreeAmountsByKeyboard() throws {
        let budget = try start("Amounts")
        // To the list, its first line, and Return.
        cell("Total spending").click()
        for _ in 0..<12 { key(.upArrow) }
        app.typeText("Dining")
        key(.return)
        type("85")
        key(.tab)
        see(rows("Dining", "$85.00").firstMatch, "the first new amount")
        type("310.5")
        key(.tab)
        see(rows("Groceries", "$310.50").firstMatch, "the second new amount")
        let before = try versions(budget.id)
        type("1050")
        key(.return)
        gone(field, "the field")
        see(rows("Housing", "$1,050.00").firstMatch, "the third new amount")
        XCTAssertNotEqual(try versions(budget.id), before)

        undoIsDimmed()
        key(.return)
        type("1000")
        key(.return)
        gone(field, "the field")
        see(rows("Housing", "$1,000.00").firstMatch, "the amount from before")
        XCTAssertEqual(try versions(budget.id), before, "every version is as it was")
    }

    func testAnAmountThatIsNoneStaysOpen() throws {
        _ = try start("Refusal")
        cell("Groceries").click()
        key(.return)
        type("")
        key(.delete)
        key(.return)
        see(table.staticTexts["table.problem"], "why")
        XCTAssertTrue(field.exists)
        key(.escape)
        gone(field, "the field")
        XCTAssertTrue(rows("Groceries", "$300.00").firstMatch.exists)
    }

    func testSeasonalAmounts() throws {
        _ = try start("Seasons")
        cell("Groceries").click()
        choose("Seasonal Amounts…")
        see(sheet, "sheet")
        let january = sheet.textFields["January"]
        see(january, "January")
        january.click()
        app.typeText("350")
        sheet.buttons["Save Seasonal Amounts"].click()
        gone(sheet, "the sheet")
        see(rows("Groceries", "Monthly · seasonal").firstMatch, "that it is seasonal")
        cell("Groceries").click()
        choose("Seasonal Amounts…")
        see(sheet, "sheet")
        XCTAssertEqual(sheet.textFields["January"].value as? String, "350.00")
        sheet.buttons["Use One Amount Every Month"].click()
        gone(sheet, "the sheet")
        see(rows("Groceries", "Monthly").firstMatch, "that it no longer is")
    }

    // MARK: Lines

    func testAddAndRemoveALine() throws {
        _ = try start("Lines")
        choose("New Budget Line…")
        see(sheet, "sheet")
        app.typeText("util")
        key(.tab)
        sheet.popUpButtons.firstMatch.click()
        app.menuItems["Yearly"].click()
        let amount = sheet.textFields["Amount"]
        amount.click()
        app.typeText("900")
        key(.return)
        gone(sheet, "the sheet")
        see(rows("Utilities", "$900.00", "Yearly").firstMatch, "the new line")

        cell("Utilities").click()
        key(.delete, .command)
        see(sheet.buttons["From Next Year"], "the choice of the year")
        sheet.buttons["Cancel"].click()
        gone(sheet, "the question")

        cell("Dining").click()
        key(.delete, .command)
        see(sheet, "question")
        XCTAssertTrue(sheet.staticTexts["Earlier months keep it."].exists)
        confirm("Remove Line")
        gone(rows("Dining", "$80.00").firstMatch, "the removed line")
    }

    // MARK: Budgets

    func testCreateFromHistoryArchiveAndRestore() throws {
        _ = try start("Other")
        let budget = name("History")
        choose("New Budget…")
        see(sheet, "sheet")
        app.typeText(budget)
        let count = sheet.staticTexts["newBudget.count"]
        see(count, "the suggestions")
        let active = sheet.checkBoxes["Make it the active budget"]
        if active.value as? Int == 1 { active.click() }
        sheet.buttons["Create Budget"].click()
        gone(sheet, "the sheet")
        XCTAssertTrue(wait { self.choice.value as? String == budget }, "the new one is not shown")
        see(cell("Total spending"), "its lines")

        choose("Archive…")
        see(sheet, "question")
        XCTAssertTrue(sheet.staticTexts["Archive \(budget)?"].exists)
        confirm("Archive")
        XCTAssertTrue(wait { self.choice.value as? String != budget }, "it is still shown")
        choice.click()
        app.menuItems["Show Archived"].click()
        choice.click()
        app.menuItems["\(budget) (archived)"].click()
        XCTAssertTrue(wait { self.choice.value as? String == "\(budget) (archived)" })
        choose("Restore")
        XCTAssertTrue(wait { self.choice.value as? String == budget }, "it is not restored")
        choose("Delete…")
        confirm("Delete")
        XCTAssertTrue(wait { self.choice.value as? String != budget }, "it is still there")
    }

    private func wait(_ isTrue: @escaping () -> Bool) -> Bool {
        let expected = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in isTrue() }, object: nil)
        return XCTWaiter().wait(for: [expected], timeout: 10) == .completed
    }

    // MARK: VoiceOver

    func testWordsForVoiceOver() throws {
        launch(.synthetic, page: "budgets")
        see(cell("Groceries"), "the lines")
        let said = table.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH 'Fuel, Over, budget $80.00, actual $'")
        ).firstMatch
        see(said, "sentence with the category, how it stands, its budget and the actual")
        XCTAssertTrue(said.label.contains(", left minus $"), said.label)
        try auditNames()
    }

    /// The controls go into the page of a small window and come back as they were.
    func testControlsComeBackToTheToolbar() {
        launch(.synthetic, page: "budgets")
        see(cell("Groceries"), "the lines")
        func inToolbar() -> Bool {
            window.toolbars.descendants(matching: .any).matching(identifier: "budgets.choice")
                .firstMatch.exists
        }
        XCTAssertTrue(wait(inToolbar))
        let (size, before) = (window.frame.size, choice.frame.size)
        resize(window, to: .zero)
        XCTAssertTrue(wait { !inToolbar() }, "the controls stayed in the toolbar")
        see(choice, "the controls in the page")
        resize(window, to: size)
        XCTAssertTrue(wait(inToolbar), "the controls did not come back")
        XCTAssertEqual(choice.frame.size, before)
    }

    // MARK: Pictures

    /// The toolbar's items grow into place when a window gets room for them.
    private func settle() { RunLoop.current.run(until: Date(timeIntervalSinceNow: 1.5)) }

    func testCapture() {
        launch(.synthetic, page: "budgets")
        see(cell("Groceries"), "the lines")
        capture("budgets", open: settle)
    }

    func testCaptureYear() {
        launch(.synthetic, page: "budgets?period=2026")
        see(cell("Groceries"), "the lines")
        capture("budgets-year", open: settle)
    }

    func testCaptureNew() {
        launch(.synthetic, page: "budgets")
        see(cell("Groceries"), "the lines")
        choose("New Budget…")
        see(sheet.staticTexts["newBudget.count"], "the suggestions")
        capture("budgets-new")
    }
}
