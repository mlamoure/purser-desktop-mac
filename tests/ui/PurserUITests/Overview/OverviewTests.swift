import XCTest

/// The first page: its groups on a full ledger and in the states of other households, a change
/// that arrives live, the keyboard's way through it, and its pictures.
final class OverviewTests: PurserUITestCase {
    private var window: XCUIElement { app.windows.firstMatch }
    private var recent: XCUIElement { window.tables["overview.recent"] }
    private var coming: XCUIElement { window.tables["overview.coming"] }
    private var attention: XCUIElement { window.tables["overview.attention"] }

    // MARK: Households

    func testAFullLedgerShowsEveryGroup() throws {
        launch(.synthetic, page: "overview")
        for title in [
            "Net worth", "Needs attention", "Spending in December", "Coming up",
            "Recent transactions",
        ] {
            XCTAssertTrue(heading(title).waitForExistence(timeout: 15), title)
        }
        XCTAssertTrue(says("$241,245.59"), "net worth")
        XCTAssertTrue(says("+$35,647.49 (+17.34%) in the past year"))
        XCTAssertTrue(says("Including unvested, $250,974.59"))
        XCTAssertTrue(says("Budget: $3,430.55 of $2,175.00, $1,255.55 over"))
        XCTAssertEqual(recent.tableRows.count, 8)
        XCTAssertEqual(coming.tableRows.count, 8)
        // The type's heading and its first three, the first of them open with its buttons.
        XCTAssertEqual(attention.tableRows.count, 4)
        XCTAssertTrue(attention.buttons.firstMatch.exists)
        try auditNames()
        XCTAssertTrue(window.links["See All 29"].exists)

        // Return opens the row in its register. The pointer is over the lists while the page scrolls.
        let page = window.scrollViews["overview"]
        page.scroll(byDeltaX: 0, deltaY: -3000)
        wait("the list is on screen") { self.window.frame.contains(self.recent.frame) }
        picture("overview-lists")
        recent.tableRows.element(boundBy: 1).click()
        app.typeKey(.return, modifierFlags: [])
        wait("the row's account is in front") { self.isInFront("Checking") }
        app.typeKey("[", modifierFlags: .command)
        wait("back on the Overview") { self.isInFront("Overview") }
        XCTAssertTrue(window.frame.contains(recent.frame), "the page is where it was")
        page.scroll(byDeltaX: 0, deltaY: 3000)
        wait("the top is on screen") {
            self.window.frame.contains(self.window.links["Spending Report"].frame)
        }
        window.links["Spending Report"].click()
        wait("the report") { self.isInFront("Spending") }
    }

    func testAnEmptyLedgerSaysWhatComes() {
        launch(.synthetic, page: "overview", scene: "empty")
        for sentence in [
            "No transactions yet: net worth history starts with the first one.", "All clear.",
            "Nothing expected in the next 30 days. Scheduled bills and paychecks show here.",
            "No spending yet this month.",
            "No transactions yet. Connect a bank feed or import a file to see them here.",
        ] {
            XCTAssertTrue(says(sentence), sentence)
        }
        XCTAssertTrue(window.buttons["Import…"].exists)
        XCTAssertFalse(recent.exists)
    }

    /// An item is decided here as on its own page: with the keyboard, and the next one comes in.
    func testAnItemIsDecidedOnTheOverview() {
        launch(.synthetic, page: "overview")
        XCTAssertTrue(attention.waitForExistence(timeout: 15))
        // The groups above it push it down while they are read.
        XCTAssertTrue(recent.waitForExistence(timeout: 15))
        let row = attention.tableRows.element(boundBy: 1)
        var place = CGRect.null
        wait("the page stands still") {
            defer { place = row.frame }
            return row.frame == place && row.buttons.firstMatch.exists
        }
        // On its first line: `click()` avoids the buttons under it, on macOS 26 by way of the
        // page's scroll bar.
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2)).click()
        wait("its list has the keyboard") { self.hasFocus(self.attention) }
        // The bank sent candidates for it: Return opens them, and the chosen one is linked.
        app.typeKey(.return, modifierFlags: [])
        let sheet = window.sheets.firstMatch
        XCTAssertTrue(sheet.tables.firstMatch.waitForExistence(timeout: 5))
        app.typeKey(.downArrow, modifierFlags: [])
        wait("one is chosen") { sheet.buttons["Link This Payment"].isEnabled }
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        wait("the next one is open") {
            self.attention.tableRows.element(boundBy: 2).buttons.firstMatch.exists
        }
        XCTAssertTrue(isInFront("Overview"))
        picture("overview-decided")
    }

    func testAMemberSeesNoSetup() {
        launch(.synthetic, page: "overview", scene: "member")
        XCTAssertTrue(recent.waitForExistence(timeout: 15))
        XCTAssertFalse(heading("Finish setting up").exists)
        XCTAssertFalse(window.buttons["Map Accounts…"].exists)
    }

    func testSetupLeadsToSettingsAndGoesAway() {
        launch(.synthetic, page: "overview", scene: "setup")
        XCTAssertTrue(heading("Finish setting up").waitForExistence(timeout: 15))
        XCTAssertTrue(window.buttons["Map Accounts…"].exists)
        window.buttons["Create a Token…"].click()
        XCTAssertTrue(app.windows["Agents & API"].waitForExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        window.buttons["Show and Record the Key…"].click()
        XCTAssertTrue(app.windows["Security"].waitForExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        window.buttons["Dismiss"].click()
        XCTAssertTrue(heading("Finish setting up").waitForNonExistence(timeout: 5))
    }

    func testANewBankAccountOpensItsOwnMapForm() {
        launch(.synthetic, page: "overview", scene: "new-accounts")
        let buttons = window.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Map or ignore '"))
        XCTAssertTrue(buttons.firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(heading("Finish setting up").exists)
        XCTAssertGreaterThan(buttons.count, 1, "one for each account")
        let button = buttons.element(boundBy: 1)
        let name = String(button.label.dropFirst("Map or ignore ".count))
        button.click()
        XCTAssertTrue(app.windows["Connections"].waitForExistence(timeout: 5))
        let field = app.windows["Connections"].sheets.firstMatch.textFields["Account name"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertEqual(field.value as? String, name)
        app.typeKey(.escape, modifierFlags: [])
        app.toolbars.buttons["Overview"].firstMatch.click()
    }

    func testNewAccountsCapture() {
        launch(.synthetic, page: "overview", scene: "new-accounts")
        XCTAssertTrue(recent.waitForExistence(timeout: 20))
        capture("new-accounts")
    }

    func testOneFailedReadLeavesTheRest() {
        launch(.synthetic, page: "overview", scene: "failed-read")
        XCTAssertTrue(says("Could not load recent transactions"))
        XCTAssertTrue(window.buttons["Try Again"].exists)
        XCTAssertTrue(coming.waitForExistence(timeout: 5))
        XCTAssertTrue(says("$241,245.59"))
        XCTAssertFalse(recent.exists)
    }

    // MARK: Live

    func testAChangeElsewhereArrivesWithoutMovingThePage() throws {
        launch(.signedIn, page: "overview")
        XCTAssertTrue(recent.waitForExistence(timeout: 20))
        let page = window.scrollViews["overview"]
        page.scroll(byDeltaX: 0, deltaY: -200)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        // The group at the top: nothing above it can grow, so it moves only when the page scrolls.
        let top = heading("Net worth")
        let before = top.frame.minY
        let payee = "Live \(UUID().uuidString.prefix(8))"
        try control(.agentWrite(payee: payee, amount: "-4.75"))
        XCTAssertTrue(
            recent.staticTexts.matching(NSPredicate(format: "value == %@", payee))
                .firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(top.frame.minY, before, accuracy: 1)
    }

    // MARK: Keyboard

    /// More than one opening: an order that depended on which read answered first was right in most.
    func testTabGoesThroughTheGroupsInOrder() {
        for opening in 1...3 { tabThroughTheGroups(opening) }
    }

    private func tabThroughTheGroups(_ opening: Int) {
        launch(.synthetic, page: "overview", scene: "member")
        XCTAssertTrue(recent.waitForExistence(timeout: 15))
        XCTAssertTrue(coming.waitForExistence(timeout: 5))
        let charts = window.images.matching(identifier: "chart")
        let named = [("net worth", 0), ("spending", 1)]
        var met: [String] = []
        for _ in 0..<30 where met.last != "recent" {
            app.typeKey(.tab, modifierFlags: [])
            let table = [("attention", attention), ("coming", coming), ("recent", recent)]
                .first { hasFocus($0.1) }
            if let name = table?.0 {
                if met.last != name { met.append(name) }
                continue
            }
            // A chart does not say that it has the keyboard, but End reads its last day or bar and
            // Home its first.
            let left = named.filter { !met.contains($0.0) }
            func values() -> [String] {
                left.map { charts.element(boundBy: $0.1).value as? String ?? "" }
            }
            app.typeKey(.end, modifierFlags: [])
            let last = values()
            app.typeKey(.home, modifierFlags: [])
            let first = values()
            for (index, chart) in left.enumerated() where last[index] != first[index] {
                met.append(chart.0)
            }
        }
        XCTAssertEqual(
            met, ["net worth", "attention", "spending", "coming", "recent"], "opening \(opening)")
    }

    func testCapture() {
        launch(.signedIn, page: "overview")
        XCTAssertTrue(recent.waitForExistence(timeout: 20))
        XCTAssertTrue(attention.waitForExistence(timeout: 10))
        // The ledger of an ordinary run has no schedules; the one of the captures has.
        XCTAssertTrue(
            coming.waitForExistence(timeout: 5) || says("Nothing expected in the next 30 days."))
        capture("overview")
    }

    // MARK: Helpers

    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: window.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func hasFocus(_ element: XCUIElement) -> Bool {
        element.exists && (element.value(forKey: "hasKeyboardFocus") as? Bool ?? false)
    }

    /// A group's name, which is a name and not a text's value.
    private func heading(_ title: String) -> XCUIElement { window.staticTexts[title] }

    /// Whether the page says it, as a text or as part of one that VoiceOver reads whole. A text
    /// with parts has them in its value, one with a name of its own in its label.
    private func says(_ sentence: String) -> Bool {
        window.staticTexts.matching(
            NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", sentence, sentence)
        ).firstMatch.waitForExistence(timeout: 15)
    }

    private func wait(_ what: String, until isTrue: () -> Bool) {
        let end = Date(timeIntervalSinceNow: 10)
        while !isTrue() {
            if Date() > end { return XCTFail("not in time: \(what); in front: \(window.title)") }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
    }
}
