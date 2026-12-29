import XCTest

/// Bills & income: schedules and their occurrences, made and changed as a person does.
///
/// The card payment needs a household with a card: `scripts/ui --profile review BillsTests`.
final class BillsTests: PurserUITestCase {
    /// The two test machines share a server, and each ends only its own schedules.
    private let prefix =
        "Suite Bills \(ProcessInfo.processInfo.operatingSystemVersion.majorVersion) "

    override func tearDown() async throws {
        if server != nil {
            try control(.named("schedules-cleanup", ["prefix": prefix]))
        }
        try await super.tearDown()
    }

    // MARK: Reading the page

    private var table: XCUIElement { app.outlines["bills"] }
    private let amount = "Amount (negative = money out)"
    private var sheet: XCUIElement { app.windows.firstMatch.sheets.firstMatch }

    /// A name no earlier run used, because ended schedules stay in the list of ended ones.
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

    /// Presses Tab until the field has the keyboard. Whether Tab stops at pop-up buttons on the way
    /// is a setting of the system.
    private func tab(to label: String, line: UInt = #line) {
        let field = sheet.textFields[label]
        for _ in 0..<12 {
            key(.tab)
            if field.value(forKey: "hasKeyboardFocus") as? Bool == true { return }
        }
        XCTFail("Tab does not reach \(label)", line: line)
    }

    /// Transaction › Schedule › `title`.
    private func choose(_ title: String, line: UInt = #line) {
        let transaction = app.menuBars.menuBarItems["Transaction"]
        transaction.click()
        let schedule = transaction.menuItems["Schedule"]
        schedule.click()
        let item = schedule.menuItems[title]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "no \(title)", line: line)
        XCTAssertTrue(item.isEnabled, "\(title) is dimmed", line: line)
        item.click()
    }

    /// Opens a schedule's lines and waits for them: a key pressed before that selects the line that
    /// says "Loading…", which goes.
    private func showOccurrences() {
        let closed = table.outlineRows.count
        choose("Show Occurrences")
        let open = NSPredicate { _, _ in
            self.table.outlineRows.count > closed && !self.cell("Loading…").exists
        }
        wait(for: [XCTNSPredicateExpectation(predicate: open, object: nil)], timeout: 10)
    }

    private func confirm(_ button: String) {
        let button = sheet.buttons[button]
        see(button, "question")
        button.click()
        gone(sheet, "the question")
    }

    private func open(_ view: String) {
        app.menuBars.menuBarItems["View"].click()
        app.menuBars.menuItems[view].click()
    }

    /// A schedule that was made elsewhere, selected on the page.
    /// It is due monthly, first in about two weeks: the server enters what is due today, and an
    /// entered occurrence cannot be changed.
    private func start(_ what: String, amount: String = "-45.00") throws -> String {
        let payee = name(what)
        let due = Calendar.current.component(.day, from: Date(timeIntervalSinceNow: 14 * 86_400))
        let monthly = "FREQ=MONTHLY;BYMONTHDAY=\(min(due, 28))"
        try control(.named("schedule", ["payee": payee, "amount": amount, "rrule": monthly]))
        launch(.signedIn, page: "bills")
        see(cell(payee), payee)
        cell(payee).click()
        return payee
    }

    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    // MARK: Schedules

    /// From the first field to the last with the keyboard alone, and again to change it.
    func testCreateAndEditByKeyboard() {
        launch(.signedIn, page: "bills")
        see(table, "table")
        let payee = name("Gym")
        app.typeKey("n", modifierFlags: [.command, .shift])
        see(sheet, "sheet")
        XCTAssertFalse(sheet.buttons["Create"].isEnabled)
        app.typeText("groc")
        tab(to: "Payee")
        app.typeText(payee)
        tab(to: "Memo")
        app.typeText("family plan")
        tab(to: amount)
        app.typeText("-45.5")
        key(.tab)
        picture("pic-new")
        XCTAssertTrue(sheet.buttons["Create"].isEnabled)
        key(.return)
        gone(sheet, "the sheet")
        see(rows(payee, "-$45.50", "Active").firstMatch, "the new schedule")

        // It is selected, and Return edits it.
        key(.return)
        see(sheet, "sheet")
        XCTAssertEqual(sheet.textFields["Payee"].value as? String, payee)
        tab(to: amount)
        app.typeKey("a", modifierFlags: .command)
        app.typeText("-47")
        key(.return)
        gone(sheet, "the sheet")
        see(rows(payee, "-$47.00").firstMatch, "the new amount")

        key(.return)
        see(sheet, "sheet")
        key(.escape)
        gone(sheet, "the sheet")
    }

    func testPauseResumeAndEnd() throws {
        let payee = try start("Journal")
        choose("Pause")
        gone(cell(payee), "the paused schedule")
        open("Paused")
        see(rows(payee, "Paused").firstMatch, "the paused schedule")
        cell(payee).click()
        choose("Resume")
        gone(cell(payee), "the resumed schedule")
        open("Active")
        see(cell(payee), "the resumed schedule")
        cell(payee).click()
        choose("End…")
        see(sheet, "question")
        XCTAssertTrue(sheet.staticTexts["This is permanent; history stays."].exists)
        confirm("End")
        gone(cell(payee), "the ended schedule")
        open("Ended")
        see(rows(payee, "Ended").firstMatch, "the ended schedule")
    }

    func testASplitSchedule() {
        launch(.signedIn, page: "bills")
        see(table, "table")
        let payee = name("Market")
        app.typeKey("n", modifierFlags: [.command, .shift])
        see(sheet, "sheet")
        app.typeText("groc")
        tab(to: "Payee")
        app.typeText(payee)
        tab(to: amount)
        app.typeText("-100")
        key(.tab)
        sheet.buttons["Split…"].click()
        fill("Line 1", "groc", "-70")
        if !sheet.comboBoxes["Line 2 category or account"].exists {
            sheet.buttons["Add a Line"].click()
        }
        fill("Line 2", "health", "-20")
        // Allowed, as on the web: the difference rule says where the rest goes.
        let sum = sheet.staticTexts.matching(
            NSPredicate(format: "value CONTAINS %@", "the schedule expects")
        ).firstMatch
        see(sum, "that the lines do not add up")
        fill("Line 2", nil, "-30")
        gone(sum, "that the lines do not add up")
        picture("pic-split")
        sheet.buttons["Create"].click()
        gone(sheet, "the sheet")
        see(cell(payee), "the split schedule")
        key(.return)
        see(sheet, "sheet")
        let second = sheet.textFields["Line 2 amount"]
        see(second, "its second line")
        XCTAssertEqual(second.value as? String, "-30.00")
        key(.escape)
    }

    private func fill(_ line: String, _ category: String?, _ amount: String) {
        if let category {
            let field = sheet.comboBoxes["\(line) category or account"]
            see(field, line)
            field.click()
            app.typeKey("a", modifierFlags: .command)
            app.typeText(category)
            key(.tab)
        }
        sheet.textFields["\(line) amount"].click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText(amount)
        key(.tab)
    }

    /// A link that leads to a schedule's form opens it once: not when the page comes back.
    func testALinkOpensTheForm() {
        launch(.synthetic, page: "bills?edit=d1efa6c6-dced-4604-9c58-f00a91a4444a")
        see(sheet, "the form")
        XCTAssertEqual(sheet.textFields["Payee"].value as? String, "City Power & Light")
        key(.escape)
        gone(sheet, "the form")
        app.typeKey("8", modifierFlags: .command)
        XCTAssertTrue(app.outlines["Accounts"].waitForExistence(timeout: 10))
        app.typeKey("[", modifierFlags: .command)
        see(cell("City Power & Light"), "the list")
        XCTAssertFalse(sheet.waitForExistence(timeout: 2), "the form is open again")
    }

    // MARK: Occurrences

    func testOverrideResetAndSkip() throws {
        let payee = try start("Water")
        showOccurrences()
        // The first line under it.
        key(.downArrow)
        let status = cell(payee)
        see(status, payee)
        key(.return)
        let field = table.textFields["Amount"]
        see(field, "field of the amount")
        field.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("-51.25")
        key(.return)
        gone(field, "the field")
        let changed = table.staticTexts.matching(
            NSPredicate(format: "value ENDSWITH %@", "$51.25")
        ).firstMatch
        see(changed, "the new amount")

        choose("Reset")
        gone(changed, "the override")

        let before = rows("-$45.00").count
        choose("Skip…")
        see(sheet, "question")
        XCTAssertTrue(sheet.staticTexts["This occurrence will not come back."].exists)
        confirm("Skip")
        let fewer = NSPredicate { _, _ in self.rows("-$45.00").count < before }
        wait(for: [XCTNSPredicateExpectation(predicate: fewer, object: nil)], timeout: 10)
    }

    func testEvidence() throws {
        _ = try start("Heating")
        showOccurrences()
        key(.downArrow)
        choose("Update Evidence…")
        see(sheet, "sheet")
        let note = sheet.textFields["Evidence"]
        note.click()
        app.typeText("The bill came by post")
        // The sheet makes room for its longest label.
        for label in ["Evidence", "Value (leave blank to keep current)"] {
            let words = sheet.staticTexts[label].firstMatch
            see(words, label)
            let needed = (label as NSString).size(
                withAttributes: [.font: NSFont.systemFont(ofSize: 13)]
            ).width
            XCTAssertGreaterThanOrEqual(words.frame.width, needed - 1, "\(label) is cut")
            XCTAssertTrue(sheet.frame.contains(words.frame), "\(label) is cut by the sheet")
        }
        XCTAssertTrue(sheet.frame.contains(note.frame), "the field is cut by the sheet")
        picture("pic-evidence")
        key(.return)
        gone(sheet, "the sheet")
        // Space shows what is known of the occurrence.
        key(.space)
        see(app.popovers.firstMatch, "details")
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        picture("pic-details")
        let line = table.outlineRows.containing(
            NSPredicate(format: "value CONTAINS 'amount estimated'")
        ).firstMatch
        XCTAssertEqual(
            app.popovers.firstMatch.frame.minY, line.frame.maxY, accuracy: 20,
            "the details are not at their row")
    }

    func testACardPaymentAndItsStatement() throws {
        launch(.signedIn, page: "bills")
        see(table, "table")
        app.typeKey("n", modifierFlags: [.command, .shift])
        see(sheet, "sheet")
        app.typeText("transfer to example card")
        key(.tab)
        guard sheet.popUpButtons["Card payment"].waitForExistence(timeout: 3) else {
            throw XCTSkip("this server has no credit card; run it with --profile review")
        }
        XCTAssertFalse(sheet.textFields["Payee"].exists, "a transfer has no payee")
        // Tab may have reached the memo already.
        sheet.textFields["Memo"].click()
        app.typeText(name("Card"))
        tab(to: amount)
        app.typeText("-50")
        sheet.popUpButtons["Card payment"].click()
        app.menuItems["Statement balance"].click()
        picture("pic-card")
        sheet.buttons["Create"].click()
        gone(sheet, "the sheet")

        // The new payment is selected. Its occurrences are of a card, so they take a statement.
        // The first is due today, so it is entered already and takes none.
        showOccurrences()
        let expected = table.staticTexts.matching(
            NSPredicate(format: "value BEGINSWITH '≈' AND value ENDSWITH '$50.00'")
        ).firstMatch
        see(expected, "the expected payment")
        expected.click()
        choose("Statement…")
        see(sheet, "sheet")
        let balance = sheet.textFields["Statement balance (as printed)"]
        balance.click()
        app.typeText("212.40")
        picture("pic-statement")
        key(.return)
        gone(sheet, "the sheet")
        let stated = table.staticTexts.matching(
            NSPredicate(format: "value ENDSWITH '$212.40'")
        ).firstMatch
        see(stated, "the statement's amount")

        // From an occurrence to its schedule.
        stated.click()
        key(.leftArrow)
        choose("End…")
        confirm("End")
    }

    // MARK: Live

    func testAChangeElsewhereUpdatesTheListAndLeavesTheSheetAlone() throws {
        _ = try start("Phone")
        key(.return)
        see(sheet, "sheet")
        let memo = sheet.textFields["Memo"]
        memo.click()
        app.typeText("half typed")
        let other = name("Internet")
        try control(.named("schedule", ["payee": other, "amount": "-60.00"]))
        see(cell(other), "the schedule made elsewhere")
        XCTAssertTrue(sheet.exists)
        XCTAssertEqual(memo.value as? String, "half typed")
        app.typeText(" and on")
        XCTAssertEqual(memo.value as? String, "half typed and on", "the keyboard stayed there")
        key(.return)
        gone(sheet, "the sheet")
    }

    // MARK: VoiceOver

    func testWordsForVoiceOver() {
        launch(.synthetic, page: "bills")
        see(cell("City Power & Light"), "the list")
        says("City Power & Light, estimated ")
        cell("Chimney Sweep").click()
        showOccurrences()
        says("overdue")
    }

    private func says(_ words: String, line: UInt = #line) {
        let found = table.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] %@", words)
        ).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 10), "nothing says “\(words)”", line: line)
    }

    // MARK: Pictures

    func testCapture() {
        launch(.synthetic, page: "bills")
        see(cell("City Power & Light"), "the list")
        capture("bills")
    }

    func testCaptureOccurrences() {
        launch(.synthetic, page: "bills")
        for name in ["City Power & Light", "PowerCo", "Chimney Sweep"] {
            see(cell(name), name)
            cell(name).click()
            showOccurrences()
        }
        capture("bills-occurrences")
    }

    func testCaptureSheet() {
        launch(.synthetic, page: "bills")
        see(cell("Example Payroll"), "the list")
        cell("Example Payroll").click()
        key(.return)
        see(sheet, "sheet")
        see(sheet.staticTexts["schedule.matched"], "the comparison")
        capture("bills-sheet")
    }
}
