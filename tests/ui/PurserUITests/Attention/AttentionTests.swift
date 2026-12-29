import XCTest

/// Needs Attention: one item of every type, decided from the keyboard. The synthetic server decides
/// as the real one does.
final class AttentionTests: PurserUITestCase {
    /// One item of each type: its line, and the button it opens with.
    private let types = [
        ("Late bills", "Alpine Ski House", "Find Payment…"),
        ("Late bills", "Wingtip Hardware", "Mark Paid…"),
        ("Unmatched entries", "Geico", "Find Transaction…"),
        ("Reconciliation adjustments", "Checking, 1 reconciliation", "Open in Register"),
        ("Bank sign changes", "Example Card, The bank", "Acknowledge"),
        ("Bank connections", "Example Credit Union", "Repair in Connections…"),
        ("Rules to closed accounts", "Rule payee contains", "Open Rules…"),
        ("Confirm matches", "PowerCo", "Confirm Match"),
        ("Confirm matches", "North Utility & North Electric", "Review Matches Individually"),
        ("Possible transfers", "Possible transfer", "Link as Transfer…"),
        ("Split entries to match", "EXAMPLE PLAN CONTRIBUTION", "Open in Register"),
        ("Uncategorized transactions", "Checking, 3 with no category", "Open in Register"),
        ("Recommended scheduled transactions", "Spotify", "Create Scheduled Transaction"),
        ("Category rules", "Split Example Warehouse", "Split Like This"),
        ("Other uncategorized transactions", "9 transactions", "Show Them"),
        ("Stale prices", "Index Brokerage", "Record Price"),
        ("Confirmed automatically", "Exxon", "Send to Review"),
    ]

    func testEveryTypeOpensWithItsButton() {
        open()
        for (type, item, button) in types {
            XCTAssertTrue(heading(type).waitForExistence(timeout: 5), type)
            // By name in the list, wherever it has scrolled to.
            reveal(item)
            line(item).click()
            XCTAssertTrue(list.buttons[button].waitForExistence(timeout: 5), "\(item): \(button)")
        }
        // Both sides of a match and how they differ: in the row's own sentence, and in one more
        // on the comparison.
        list.scroll(byDeltaX: 0, deltaY: 5000)
        reveal("PowerCo")
        line("PowerCo").click()
        let comparison = element("Scheduled: ")
        XCTAssertTrue(comparison.waitForExistence(timeout: 5))
        let row = list.cells.matching(
            NSPredicate(format: "label CONTAINS 'Return: Confirm Match'")
        ).firstMatch
        XCTAssertTrue(row.exists)
        for part in ["Scheduled: ", "Bank: ", "$180.00", "$95.00", "$85.00 less"] {
            XCTAssertTrue(comparison.label.contains(part), comparison.label)
            XCTAssertTrue(row.label.contains(part), row.label)
        }
    }

    /// No pointer: Return decides what is open and the next opens; Down passes what leads
    /// elsewhere.
    func testClearedFromTheKeyboard() {
        launch(.synthetic, page: "overview")
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        XCTAssertTrue(line("Wingtip Hardware").waitForExistence(timeout: 10))
        let before = sidebarCount
        XCTAssertGreaterThan(before, 0)

        // The keyboard is in the sidebar still, and View › Sort By is the list's.
        app.menuBars.menuBarItems["View"].click()
        let sortBy = app.menuBars.menuItems["Sort By"]
        sortBy.hover()
        XCTAssertTrue(sortBy.menuItems["Oldest First"].waitForExistence(timeout: 5))
        XCTAssertTrue(sortBy.menuItems["Oldest First"].isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])

        // Its scroll bar can be a stop too.
        for _ in 0..<8 where !hasKeyboard(list) { app.typeKey(.tab, modifierFlags: []) }
        XCTAssertTrue(hasKeyboard(list), "Tab reaches the list")

        // The first has a bank feed: a sheet of candidates, where the arrows choose. None has the
        // same amount, so Return alone links nothing.
        app.typeKey(.return, modifierFlags: [])
        let link = sheet.buttons["Link This Payment"]
        XCTAssertTrue(sheet.tables.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(link.isEnabled)
        app.typeKey(.downArrow, modifierFlags: [])
        wait("one is chosen") { link.isEnabled }
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))

        // The bills without a feed: Return opens the sheet, Return records it.
        for bill in ["Wingtip Hardware", "Proseware Pharmacy"] {
            waitOpen(bill)
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(sheet.waitForExistence(timeout: 5), bill)
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 10), bill)
        }
        waitOpen("Tailspin Transit")
        wait("the sidebar follows") { self.sidebarCount == before - 3 }

        // The matches, by typing the first one's name.
        app.typeText("PowerCo")
        for match in ["PowerCo", "Example Payroll", "Alder Studio", "Birch", "Example Consulting"] {
            waitOpen(match)
            app.typeKey(.return, modifierFlags: [])
            // What the difference means for the schedule: No Thanks.
            wait("\(match) asks") { self.list.buttons["No Thanks"].exists }
            app.typeKey(.return, modifierFlags: [])
        }
        waitOpen("Cedar Workshops")
        wait("the sidebar follows") { self.sidebarCount == before - 8 }
        app.typeKey(.return, modifierFlags: [])
        wait("the bank's text") { self.list.buttons["No Thanks"].exists }
        app.typeKey(.return, modifierFlags: [])

        // The pair needs a choice: Return goes to it, an arrow chooses, Escape comes back.
        waitOpen("North Utility & North Electric")
        app.typeKey(.return, modifierFlags: [])
        app.typeKey(.downArrow, modifierFlags: [])
        wait("both are chosen") { self.list.buttons["Confirm Both"].isEnabled }
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])

        for transfer in ["Possible transfer", "Example Payroll"] {
            waitOpen(transfer)
            app.typeKey(.return, modifierFlags: [])
            let action = sheet.buttons[transfer == "Example Payroll" ? "Match" : "Link"]
            XCTAssertTrue(action.waitForExistence(timeout: 5))
            wait("the rule is read") { action.isEnabled }
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        }
        // These lead to their registers.
        waitOpen("EXAMPLE PLAN CONTRIBUTION")
        for _ in 0..<4 { app.typeKey(.downArrow, modifierFlags: []) }
        for schedule in ["Spotify", "City Utilities", "Acme Corp Payroll", "Split Example"] {
            waitOpen(schedule)
            app.typeKey(.return, modifierFlags: [])
        }
        waitOpen("Securities trades")
        app.typeKey(.return, modifierFlags: [])
        wait("the draft") { self.list.buttons["Leave as Draft"].exists }
        app.typeKey(.return, modifierFlags: [])
        waitOpen("9 transactions")
        app.typeKey(.downArrow, modifierFlags: [])

        // A price is typed; Return in its field records it.
        waitOpen("Index Brokerage")
        app.typeKey(.return, modifierFlags: [])
        app.typeText("121.50")
        app.typeKey(.return, modifierFlags: [])
        waitOpen("Exxon")
    }

    func testABatchIsTakenBackOneByOne() {
        open()
        reveal("Birch Music School")
        let before = sidebarCount
        list.buttons["Confirm 2 with Small Differences"].click()
        wait("both are decided") { self.sidebarCount == before - 2 }
        XCTAssertFalse(list.buttons["Confirm 2 with Small Differences"].exists)
        undoIsDimmed()
        for match in ["Birch Music School", "Example Consulting"] {
            reveal(match)
            let undo = list.buttons["Undo: \(match)"]
            // Half a row at the window's edge can be clicked, but the edge takes the click.
            let edge = app.windows.firstMatch.frame.maxY - 30
            if undo.frame.maxY > edge { list.scroll(byDeltaX: 0, deltaY: -100) }
            undo.click()
            XCTAssertTrue(undo.waitForNonExistence(timeout: 10), match)
        }
        wait("both are back") { self.sidebarCount == before }
        XCTAssertTrue(
            list.buttons["Confirm 2 with Small Differences"].waitForExistence(timeout: 5))
    }

    func testTheCommandsAndUndoOfOne() {
        open()
        reveal("PowerCo")
        line("PowerCo").click()
        let before = sidebarCount
        app.typeKey(.return, modifierFlags: .command)
        wait("it is confirmed") { self.sidebarCount == before - 1 }
        undoIsDimmed()
        // Its own button, as on the web.
        list.buttons["Undo: PowerCo"].click()
        wait("it is back") { self.sidebarCount == before }

        app.menuBars.menuBarItems["Transaction"].click()
        let transaction = app.menuBars.menuBarItems["Transaction"]
        XCTAssertTrue(transaction.menuItems["notThisOne"].isEnabled)
        XCTAssertFalse(transaction.menuItems["findTransfer"].isEnabled)
        let decide = transaction.menuItems["Decide"]
        decide.hover()
        XCTAssertTrue(decide.menuItems["Confirm Match"].waitForExistence(timeout: 5))
        XCTAssertTrue(decide.menuItems["Open in Register"].exists)
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
    }

    func testDecidedSomewhereElse() {
        open(mode: "elsewhere")
        reveal("PowerCo")
        line("PowerCo").click()
        app.typeKey(.return, modifierFlags: [])
        let words = NSCompoundPredicate(orPredicateWithSubpredicates: [
            .words("already"), .words("Already"),
        ])
        XCTAssertTrue(
            list.descendants(matching: .any).matching(words).firstMatch.waitForExistence(timeout: 5)
        )
        XCTAssertFalse(app.sheets.firstMatch.exists)
        undoIsDimmed()
    }

    func testAFailedCheckTriesAgain() {
        launch(.synthetic, page: "attention", environment: [variable: "failing"])
        let again = app.windows.firstMatch.buttons["Try Again"].firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["The server is starting."].exists)
        again.click()
        XCTAssertTrue(line("Wingtip Hardware").waitForExistence(timeout: 10))
    }

    func testNothingWaits() {
        launch(.synthetic, page: "attention", environment: [variable: "empty"])
        let nothing = app.windows.firstMatch.staticTexts["All clear."]
        XCTAssertTrue(nothing.waitForExistence(timeout: 10))
        XCTAssertEqual(sidebarCount, 0)
    }

    func testALinkOpensItsItem() throws {
        launch(.synthetic, page: "attention:late_bills")
        waitOpen("Alpine Ski House")
        try auditNames()
        launch(.synthetic, page: "attention:recommended_schedules")
        waitOpen("Spotify")
    }

    func testTheSheets() {
        open()
        line("Alpine Ski House").click()
        list.buttons["Find Payment…"].click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(sheet.tables.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(sheet.buttons["Link This Payment"].isEnabled, "nothing is chosen")
        app.typeKey(.downArrow, modifierFlags: [])
        wait("one is chosen") { self.sheet.buttons["Link This Payment"].isEnabled }
        keep(sheet, as: "attention-find")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

        line("Wingtip Hardware").click()
        list.buttons["Mark Paid…"].click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        keep(sheet, as: "attention-mark-paid")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

        list.menuButtons["Change Expected Date"].click()
        list.menuItems["Choose Date…"].click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        keep(sheet, as: "attention-date")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

        reveal("Possible transfer")
        line("Possible transfer").click()
        list.buttons["Link as Transfer…"].click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(sheet.checkBoxes.firstMatch.waitForExistence(timeout: 5))
        sheet.checkBoxes.firstMatch.click()
        keep(sheet, as: "attention-link")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
    }

    func testCapture() {
        launch(.signedIn, page: "attention")
        XCTAssertTrue(list.waitForExistence(timeout: 20))
        wait("everything is read") { !self.element("Loading").exists }
        capture("attention")
    }

    // MARK: Helpers

    private let variable = "PURSER_SYNTHETIC_ATTENTION"

    private func open(mode: String? = nil) {
        launch(
            .synthetic, page: "attention", environment: mode.map { [variable: $0] } ?? [:])
        XCTAssertTrue(line("Wingtip Hardware").waitForExistence(timeout: 10))
        wait("everything is read") { !self.element("Loading").exists }
    }

    private var list: XCUIElement { app.windows.firstMatch.tables["attention.list"] }
    private var sheet: XCUIElement { app.windows.firstMatch.sheets.firstMatch }

    /// What VoiceOver reads for it starts so.
    private func element(_ start: String) -> XCUIElement {
        list.descendants(matching: .any).matching(
            .words(start, atStart: true)
        ).firstMatch
    }

    private func line(_ title: String) -> XCUIElement { element(title) }
    private func heading(_ title: String) -> XCUIElement {
        list.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", title + ", ")).firstMatch
    }

    /// Scrolls until the item can be clicked.
    private func reveal(_ title: String) {
        for _ in 0..<30 where !line(title).isHittable { list.scroll(byDeltaX: 0, deltaY: -150) }
        XCTAssertTrue(line(title).isHittable, title)
    }

    private func waitOpen(
        _ title: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let open = list.tableRows.matching(NSPredicate(format: "selected == true")).firstMatch
        let text = open.staticTexts.matching(NSPredicate(format: "value BEGINSWITH %@", title))
        wait("\(title) is open", file: file, line: line) { text.firstMatch.exists }
    }

    private var sidebarCount: Int {
        let row = app.windows.firstMatch.outlines["sidebar"].cells.matching(
            NSPredicate(format: "label BEGINSWITH 'Needs attention'")
        ).firstMatch
        let digits = row.label.split { !$0.isNumber }.first
        return digits.flatMap { Int($0) } ?? 0
    }

    private func hasKeyboard(_ element: XCUIElement) -> Bool {
        element.value(forKey: "hasKeyboardFocus") as? Bool ?? false
    }

    private func keep(_ element: XCUIElement, as name: String) {
        let picture = XCTAttachment(screenshot: element.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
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
