import XCTest

/// The Accounts page: the list and its folds, syncing, and adding an account and an asset. The
/// synthetic server's first sync brings rows, the second nothing, the third fails for one bank, and
/// then the day's requests are used.
final class AccountsTests: PurserUITestCase {
    func testTheListByKeyboardAndItsFolds() {
        launch(.synthetic, page: "accounts")
        XCTAssertTrue(row("Joint Checking").waitForExistence(timeout: 10))
        // One sentence for the row: the name, the type, the balance, the bank and its last sync.
        let spoken = row("Joint Checking").label
        for part in ["Checking account", "$", "synced through SimpleFIN", "last synced "] {
            XCTAssertTrue(spoken.contains(part), spoken)
        }
        XCTAssertTrue(row("Banking").label.contains(" accounts, $"), row("Banking").label)

        // Fold Banking with the keyboard, and it stays so after a quit.
        list.click()
        row("Banking").click()
        app.typeKey(.home, modifierFlags: [])
        app.typeText("Joint")
        app.typeKey(.return, modifierFlags: [])
        expect(front: "Joint Checking")
        app.typeKey("[", modifierFlags: .command)
        expect(front: "Accounts")
        app.typeKey(.return, modifierFlags: .command)
        wait("a new tab") { self.app.windows.firstMatch.tabs.count == 2 }
        expect(front: "Joint Checking")
        app.typeKey("w", modifierFlags: .command)
        expect(front: "Accounts")

        list.disclosureTriangles.firstMatch.click()
        XCTAssertTrue(row("Joint Checking").waitForNonExistence(timeout: 5))
        app.terminate()
        launch(.synthetic, page: "accounts")
        XCTAssertTrue(row("Banking").waitForExistence(timeout: 10))
        XCTAssertFalse(row("Joint Checking").exists, "the group is still folded")
        list.disclosureTriangles.firstMatch.click()
        XCTAssertTrue(row("Joint Checking").waitForExistence(timeout: 5))
    }

    func testHiddenAndClosedAccounts() {
        launch(.synthetic, page: "accounts")
        XCTAssertTrue(row("Joint Checking").waitForExistence(timeout: 10))
        XCTAssertFalse(row("Old Rewards Card").exists)
        choose("View", "Show Hidden Accounts")
        XCTAssertTrue(row("Old Rewards Card").waitForExistence(timeout: 5))
        XCTAssertTrue(row("Old Rewards Card").label.contains(", hidden, "))
        app.toolbars.buttons["Filter"].firstMatch.click()
        let closed = app.popovers.checkBoxes["Show Closed"]
        XCTAssertTrue(closed.waitForExistence(timeout: 5))
        closed.click()
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(row("Holiday Savings").waitForExistence(timeout: 5))
        XCTAssertTrue(row("Holiday Savings").label.contains(", closed, "))
        for (filter, name) in [
            ("Show Hidden", "Old Rewards Card"), ("Show Closed", "Holiday Savings"),
        ] {
            app.windows.firstMatch.buttons["Remove filter: \(filter)"].click()
            XCTAssertTrue(row(name).waitForNonExistence(timeout: 5))
        }
    }

    func testSyncing() {
        launch(.synthetic, page: "accounts")
        XCTAssertTrue(row("Joint Checking").waitForExistence(timeout: 10))
        // Nothing is selected, so there is no account to sync.
        XCTAssertFalse(isEnabled("Account", "Sync Now"))
        row("Joint Checking").click()
        app.typeKey("r", modifierFlags: .command)
        expect(line: "3 new transactions")
        app.typeKey("r", modifierFlags: [.command, .shift])
        expect(line: "No new transactions · 2 connections synced")
        app.typeKey("r", modifierFlags: [.command, .shift])
        expect(line: "No new transactions · 1 of 2 connections synced")
        XCTAssertTrue(line.contains("SimpleFIN did not sync: "), line)

        // The day's requests are used: dimmed, and the shortcut sends nothing.
        wait("dimmed") { !self.isEnabled("Account", "Sync All Accounts") }
        XCTAssertFalse(isEnabled("Account", "Sync Now"))

        app.windows.firstMatch.buttons["Open Connections in Settings"].click()
        XCTAssertTrue(app.windows["Connections"].waitForExistence(timeout: 5))
        // Settings remembers its pane, also for the tests that follow.
        app.toolbars.buttons["General"].click()
        XCTAssertTrue(app.windows["General"].waitForExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        app.typeKey("4", modifierFlags: .command)
        expect(front: "Spending")
        XCTAssertFalse(app.staticTexts["sync.line"].exists, "another page says nothing of it")
    }

    func testAddingAnAccount() {
        launch(.synthetic, page: "overview")
        expect(front: "Overview")
        choose("Account", "New Account…")
        let add = sheet.buttons["Add Account"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        XCTAssertFalse(add.isEnabled, "it has no name yet")
        XCTAssertTrue(sheet.textFields["Currency"].exists)
        XCTAssertTrue(sheet.popUpButtons["Account type"].exists)
        if !suite.capturing { capture("accounts-new-account") }
        type("Example Cash", in: "Name")
        XCTAssertTrue(add.isEnabled)
        app.typeKey(.return, modifierFlags: [])
        expect(front: "Example Cash")
        XCTAssertTrue(sidebar("Example Cash").waitForExistence(timeout: 5))

        // The same path again is refused, and the sheet stays.
        choose("Account", "New Account…")
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        type("Example Cash", in: "Name")
        app.typeKey(.return, modifierFlags: [])
        let refusal = sheet.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS 'already exists'"))
        XCTAssertTrue(refusal.firstMatch.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    }

    func testAddingAnAsset() {
        launch(.synthetic, page: "accounts")
        XCTAssertTrue(row("Joint Checking").waitForExistence(timeout: 10))
        choose("Account", "New Account…")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        sheet.radioButtons["Asset"].click()
        let add = sheet.buttons["Add Asset"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        type("Example Boat", in: "Name")
        sheet.popUpButtons["Kind"].click()
        app.menuItems["Boat"].click()
        let price = sheet.textFields["Purchase price"]
        price.click()
        price.typeText("12500.00")
        XCTAssertTrue(add.isEnabled)
        add.click()
        expect(front: "Example Boat")
        XCTAssertTrue(sidebar("Example Boat").waitForExistence(timeout: 5))
        XCTAssertTrue(sidebar("Example Boat").label.contains("$12,500.00"))
        app.typeKey("8", modifierFlags: .command)
        XCTAssertTrue(row("Example Boat").waitForExistence(timeout: 5))
        XCTAssertTrue(row("Example Boat").label.contains("Boat, $12,500.00"))
    }

    /// The balances are the sidebar's, from a real server.
    func testBalancesAreTheSidebars() throws {
        launch(.signedIn, page: "accounts")
        XCTAssertTrue(list.waitForExistence(timeout: 15))
        XCTAssertTrue(row("Banking").waitForExistence(timeout: 15))
        XCTAssertTrue(sidebar("Banking").waitForExistence(timeout: 15))
        let money = #/[−-]?\$[\d,]+\.\d\d/#
        var rows = 0
        var compared = 0
        for cell in list.cells.allElementsBoundByIndex where !cell.label.isEmpty {
            let name = String(cell.label.replacing("Favorite, ", with: "").prefix { $0 != "," })
            guard let shown = cell.label.firstMatch(of: money)?.output else { continue }
            rows += 1
            for same in [sidebar(name), sidebar("Favorite, " + name)] where same.exists {
                XCTAssertTrue(same.label.contains(shown), "\(cell.label) / \(same.label)")
                compared += 1
            }
        }
        // The suite's ledger has one account, so a group and the account.
        XCTAssertGreaterThanOrEqual(rows, 2)
        XCTAssertEqual(compared, rows, "a row is not in the sidebar")
        for button in app.toolbars.buttons.allElementsBoundByIndex {
            XCTAssertFalse(button.label.isEmpty, button.debugDescription)
        }
        try auditNames()
    }

    func testCapture() {
        launch(.signedIn, page: "accounts")
        XCTAssertTrue(row("Banking").waitForExistence(timeout: 15))
        capture("accounts")
    }

    func testCaptureNewAsset() {
        launch(.signedIn, page: "accounts")
        XCTAssertTrue(row("Banking").waitForExistence(timeout: 15))
        choose("Account", "New Account…")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        sheet.radioButtons["Asset"].click()
        XCTAssertTrue(sheet.buttons["Add Asset"].waitForExistence(timeout: 5))
        capture("accounts-new")
    }

    // MARK: Helpers

    private var list: XCUIElement { app.windows.firstMatch.outlines["accounts"] }
    private var sheet: XCUIElement { app.windows.firstMatch.sheets.firstMatch }

    private var line: String {
        let line = app.windows.firstMatch.staticTexts["sync.line"]
        return line.exists ? line.value as? String ?? "" : ""
    }

    private func row(_ name: String) -> XCUIElement { cell(name, in: list) }

    private func sidebar(_ name: String) -> XCUIElement {
        cell(name, in: app.windows.firstMatch.outlines["sidebar"])
    }

    /// A row by the start of what VoiceOver says for it.
    private func cell(_ name: String, in outline: XCUIElement) -> XCUIElement {
        outline.cells.matching(
            NSPredicate(
                format: "label == %@ OR label BEGINSWITH %@ OR label BEGINSWITH %@", name,
                name + ", ", "Favorite, \(name), ")
        ).firstMatch
    }

    private func choose(_ menu: String, _ item: String) {
        app.menuBars.menuBarItems[menu].click()
        app.menuBars.menuBarItems[menu].menuItems[item].click()
    }

    private func isEnabled(_ menu: String, _ item: String) -> Bool {
        app.menuBars.menuBarItems[menu].click()
        let isEnabled = app.menuBars.menuBarItems[menu].menuItems[item].isEnabled
        app.typeKey(.escape, modifierFlags: [])
        return isEnabled
    }

    private func type(_ text: String, in field: String) {
        let field = sheet.textFields[field]
        field.click()
        field.typeText(text)
    }

    private func expect(line words: String, file: StaticString = #filePath, line: UInt = #line) {
        wait("the line says \(words)", file: file, line: line) { self.line.hasPrefix(words) }
    }

    private func expect(
        front title: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        wait("\(title) is in front", file: file, line: line) {
            app.windows.count > 0 && isInFront(title)
        }
    }

    private func wait(
        _ what: String, file: StaticString = #filePath, line: UInt = #line,
        until isTrue: () -> Bool
    ) {
        let end = Date(timeIntervalSinceNow: 10)
        while !isTrue() {
            if Date() > end {
                let titles = app.windows.allElementsBoundByIndex.map(\.title)
                return XCTFail(
                    "not in time: \(what); windows: \(titles); line: \(self.line)", file: file,
                    line: line)
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
    }
}
