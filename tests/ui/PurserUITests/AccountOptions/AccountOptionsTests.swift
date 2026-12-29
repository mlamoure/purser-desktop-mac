import XCTest

/// The Account menu as a person uses it, from the menu bar and by keyboard.
@MainActor
final class AccountOptionsTests: AccountUITestCase {
    private var sheet: XCUIElement { app.sheets.firstMatch }

    /// Chooses an option and waits for its sheet.
    private func choose(_ item: String, on account: String? = nil) {
        if let account { open(account) }
        app.menuBars.menuBarItems["Account"].click()
        let option = menu("Account", item)
        XCTAssertTrue(option.waitForExistence(timeout: 5), item)
        wait("\(item) can be chosen") { option.isEnabled }
        option.click()
    }

    private func openSheet(_ item: String, on account: String? = nil) {
        choose(item, on: account)
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "the sheet of \(item)")
    }

    private func isOffered(_ item: String) -> Bool {
        app.menuBars.menuBarItems["Account"].click()
        defer { app.typeKey(.escape, modifierFlags: []) }
        let option = menu("Account", item)
        return option.waitForExistence(timeout: 5) && option.isEnabled
    }

    private func field(_ label: String) -> XCUIElement {
        sheet.descendants(matching: .any).matching(
            NSPredicate(
                format: "label == %@ AND (elementType == %d OR elementType == %d)", label,
                XCUIElement.ElementType.textField.rawValue,
                XCUIElement.ElementType.textView.rawValue)
        ).firstMatch
    }

    private func type(_ text: String, in label: String) {
        let field = field(label)
        XCTAssertTrue(field.waitForExistence(timeout: 5), label)
        field.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText(text)
    }

    /// Words anywhere in the sheet.
    private func says(_ words: String) -> XCUIElement {
        sheet.descendants(matching: .any).matching(
            NSCompoundPredicate(orPredicateWithSubpredicates: [
                .words(words), NSPredicate(format: "title CONTAINS %@", words),
            ])
        ).firstMatch
    }

    private func box(_ words: String) -> XCUIElement {
        sheet.checkBoxes.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func inSidebar(_ words: String) -> XCUIElement {
        app.outlines["sidebar"].cells.matching(NSPredicate(format: "label CONTAINS %@", words))
            .firstMatch
    }

    private func press(_ button: String) {
        let button = sheet.buttons[button].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        wait("\(button) can be pressed") { button.isEnabled }
        button.click()
    }

    private func gone() { wait("the sheet is closed") { !sheet.exists } }

    // MARK: Reconcile

    func testReconcileToAStatement() {
        openSheet("Reconcile…", on: "Joint Checking")
        XCTAssertTrue(says("7 dated on or before Dec 26").waitForExistence(timeout: 10))
        // The bank's own balance is offered first, and differs.
        XCTAssertTrue(says("Online balance: $14,777.49 as of Dec 26").exists)
        XCTAssertTrue(sheet.buttons["Record $458.00 as an Adjustment"].waitForExistence(timeout: 5))
        XCTAssertFalse(sheet.buttons["Done"].isEnabled)
        sheet.radioButtons["A statement"].click()
        type("14319.49\t", in: "Ending balance")
        XCTAssertTrue(says("Same").waitForExistence(timeout: 5))
        press("Done")
        gone()
        XCTAssertTrue(
            text(containing: "Reconciled to $14,319.49 as of Dec 26, 2026.")
                .waitForExistence(timeout: 5))
        XCTAssertFalse(text(containing: "Adjustment recorded").exists)
    }

    func testReconcileWithAnAdjustmentByKeyboard() {
        openSheet("Reconcile…", on: "Joint Checking")
        XCTAssertTrue(says("7 dated").waitForExistence(timeout: 10))
        let coho = box("Coho Vineyard")
        XCTAssertTrue(coho.exists)
        XCTAssertEqual(coho.value as? Int, 0, "a posted balance starts with nothing ticked")
        // Space ticks the selected row.
        sheet.staticTexts["Coho Vineyard"].firstMatch.click()
        app.typeKey(" ", modifierFlags: [])
        wait("it is ticked") { box("Coho Vineyard").value as? Int == 1 }
        let record = sheet.buttons["Record $522.20 as an Adjustment"]
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        XCTAssertTrue(says("Ticked -$64.20 · 1").exists)
        wait("it can be recorded") { record.isEnabled }
        record.click()
        gone()
        XCTAssertTrue(
            text(
                containing: "Reconciled to $14,777.49 as of Dec 26, 2026. "
                    + "Adjustment recorded: $522.20."
            ).waitForExistence(timeout: 5))
    }

    func testAFirstReconcileWithoutAFeedStartsTicked() {
        openSheet("Reconcile…", on: "Savings")
        XCTAssertTrue(says("7 dated").waitForExistence(timeout: 10))
        XCTAssertFalse(says("Online balance").exists)
        XCTAssertEqual(box("Example Bistro").value as? Int, 1)
        XCTAssertFalse(sheet.buttons["Done"].isEnabled, "no balance is typed")
        // The list's own box clears everything, and ticks it again.
        sheet.checkBoxes["All"].click()
        wait("nothing is ticked") { box("Example Bistro").value as? Int == 0 }
        sheet.checkBoxes["All"].click()
        wait("everything is ticked") { box("Example Bistro").value as? Int == 1 }
        type("1487.50\t", in: "Ending balance")
        XCTAssertTrue(says("Same").waitForExistence(timeout: 5))
        // Cancel writes nothing.
        app.typeKey(.escape, modifierFlags: [])
        gone()
        XCTAssertFalse(text(containing: "Reconciled to").exists)
        openSheet("Reconcile…")
        XCTAssertTrue(says("7 dated").waitForExistence(timeout: 10))
    }

    func testABrokeragesCashIsReconciled() {
        launch(.synthetic, page: "account:Index Brokerage")
        openSheet("Reconcile…")
        type("25.00\t", in: "Statement balance")
        XCTAssertTrue(says("posts an adjustment of +$25.00").waitForExistence(timeout: 5))
        press("Reconcile")
        gone()
        XCTAssertTrue(
            text(containing: "Reconciled: an adjustment of +$25.00").waitForExistence(timeout: 5))
    }

    // MARK: Match

    func testMergeSplitEntries() {
        openSheet("Match Split Entries…", on: "Joint Checking")
        XCTAssertTrue(box("Split entry Example Payroll").waitForExistence(timeout: 10))
        XCTAssertFalse(sheet.buttons["Match"].isEnabled)
        box("$100.00").click()
        box("$300.00").click()
        XCTAssertTrue(says("Difference $200.00").waitForExistence(timeout: 5))
        XCTAssertFalse(sheet.buttons["Match"].isEnabled)
        box("$200.00").click()
        XCTAssertTrue(says("The two sides agree.").waitForExistence(timeout: 5))
        XCTAssertTrue(says("covering 2 split entries").waitForExistence(timeout: 5))
        press("Match")
        gone()
        openSheet("Match Split Entries…")
        XCTAssertTrue(box("$325.00").waitForExistence(timeout: 10))
        XCTAssertFalse(box("$100.00").exists)
    }

    func testNothingToMerge() {
        openSheet("Match Split Entries…", on: "Savings")
        XCTAssertTrue(
            says("No split entry is waiting for a bank transaction on this account.")
                .waitForExistence(timeout: 10))
        press("Done")
        gone()
    }

    // MARK: Closing

    func testCloseAndReopen() {
        // Not one with thousands of rows: the test would read each of them to find the sheet.
        launch(.synthetic, page: "account:Example Card")
        openSheet("Close Account…")
        XCTAssertTrue(says("Purser will post a final balancing transaction of").exists)
        press("Close Account")
        gone()
        wait("it can be reopened") { isOffered("Reopen Account…") }
        XCTAssertFalse(isOffered("Rename…"))
        XCTAssertFalse(isOffered("Reconcile…"))
        choose("Reopen Account…")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(says("It will accept writes again.").exists)
        press("Reopen Account")
        gone()
        wait("it is open") { isOffered("Rename…") }
    }

    func testARefusalIsSaidInTheSheet() {
        openSheet("Close Account…", on: "Joint Checking")
        press("Close Account")
        XCTAssertTrue(says("active schedules").waitForExistence(timeout: 5))
        XCTAssertTrue(sheet.buttons["Cancel"].isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        gone()
    }

    // MARK: Settings

    func testANewNameShowsAtOnce() {
        openSheet("Rename…", on: "Savings")
        type("Rainy Day", in: "Name")
        app.typeKey(.return, modifierFlags: [])
        gone()
        wait("the title") { app.windows.firstMatch.title.hasPrefix("Rainy Day") }
        XCTAssertTrue(inSidebar("Rainy Day").waitForExistence(timeout: 5))
    }

    func testTheLedgerPathIsUnderADisclosure() {
        openSheet("Rename…", on: "Savings")
        XCTAssertFalse(field("Ledger path").exists)
        sheet.disclosureTriangles.firstMatch.click()
        XCTAssertTrue(field("Ledger path").waitForExistence(timeout: 5))
        XCTAssertTrue(field("Description").exists)
    }

    func testAMinimumBalance() {
        openSheet("Minimum Balance…", on: "Joint Checking")
        press("Clear Minimum balance")
        type("750.00", in: "Minimum balance")
        press("Save")
        gone()
        openSheet("Minimum Balance…")
        XCTAssertEqual(field("Minimum balance").value as? String, "750.00")
    }

    func testTheSourceOfHoldingsAsksFirst() {
        launch(.synthetic, page: "account:Index Brokerage")
        openSheet("Holdings Settings…")
        sheet.popUpButtons["Holdings come from"].click()
        app.menuItems["from SimpleFIN"].click()
        press("Save")
        let alert = app.sheets.containing(.button, identifier: "Take Holdings from SimpleFIN")
            .firstMatch
        XCTAssertTrue(app.buttons["Take Holdings from SimpleFIN"].waitForExistence(timeout: 5))
        XCTAssertTrue(alert.exists)
        app.buttons["Take Holdings from SimpleFIN"].click()
        // This one has no feed, and the server says so in the sheet.
        XCTAssertTrue(says("no feed mapping").waitForExistence(timeout: 5))
    }

    func testAMemberHasNoFeedSettings() {
        launch(.synthetic, page: "account:Joint Checking", scene: "member")
        XCTAssertTrue(register.waitForExistence(timeout: 20))
        XCTAssertFalse(isOffered("Bank Feed Settings…"))
        XCTAssertFalse(isOffered("Kind and Tax Type…"))
    }

    // MARK: Where the menu is repeated

    func testTheToolbarAndTheSidebarRepeatTheMenu() {
        open("Joint Checking")
        app.toolbars.firstMatch.descendants(matching: .any)["Account Options"].firstMatch.click()
        XCTAssertTrue(app.menuItems["Hide Account"].firstMatch.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        inSidebar("Savings, $").coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)
        ).rightClick()
        let hide = app.menuItems.matching(identifier: "hideAccount").allElementsBoundByIndex
            .first { $0.isHittable }
        XCTAssertNotNil(hide)
        hide?.click()
        wait("it is gone") { !inSidebar("Savings, $").exists }
        undoIsDimmed()
    }
}

/// How each sheet looks, for scripts/capture.
@MainActor
final class AccountOptionsCaptureTests: AccountUITestCase {
    private func show(
        _ item: String, on account: String, _ name: String, then prepare: () -> Void = {}
    ) {
        launch(.synthetic, page: "account:\(account)")
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(app.windows.firstMatch.title.hasPrefix(account))
        app.menuBars.menuBarItems["Account"].click()
        let option = menu("Account", item)
        wait("\(item) can be chosen") { option.isEnabled }
        option.click()
        XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 10))
        prepare()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        capture(name)
    }

    func testRename() {
        show("Rename…", on: "Joint Checking", "option-rename") {
            app.sheets.firstMatch.disclosureTriangles.firstMatch.click()
        }
    }
    func testType() { show("Account Type…", on: "Joint Checking", "option-type") }
    func testMinimum() { show("Minimum Balance…", on: "Joint Checking", "option-minimum") }
    func testLimit() { show("Credit Limit…", on: "Example Card", "option-limit") }
    func testDay() { show("Statement Closing Day…", on: "Example Card", "option-day") }
    func testKind() { show("Kind and Tax Type…", on: "Index Brokerage", "option-kind") }
    func testHoldings() { show("Holdings Settings…", on: "Index Brokerage", "option-holdings") }
    func testSecured() { show("Secured By…", on: "Mortgage", "option-secured") }
    func testStarting() {
        show("Starting Balance from Bank…", on: "Joint Checking", "option-starting")
    }
    func testFeed() { show("Bank Feed Settings…", on: "Joint Checking", "option-feed") }
    func testClose() { show("Close Account…", on: "Example Card", "option-close") }
    func testCash() { show("Reconcile…", on: "Index Brokerage", "option-cash") }
    func testReconcile() {
        show("Reconcile…", on: "Joint Checking", "option-reconcile") {
            let box = app.sheets.firstMatch.checkBoxes.matching(
                NSPredicate(format: "label CONTAINS 'Coho Vineyard'")
            ).firstMatch
            XCTAssertTrue(box.waitForExistence(timeout: 10))
            box.click()
        }
    }
    func testMerge() {
        show("Match Split Entries…", on: "Joint Checking", "option-merge") {
            for amount in ["$100.00", "$200.00", "$300.00"] {
                let box = app.sheets.firstMatch.checkBoxes.matching(
                    NSPredicate(format: "label CONTAINS %@", amount)
                ).firstMatch
                XCTAssertTrue(box.waitForExistence(timeout: 10))
                box.click()
            }
        }
    }
}
