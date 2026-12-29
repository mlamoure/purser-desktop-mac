import XCTest

/// What the tests of editing share.
class AccountEditingUITestCase: AccountUITestCase {
    func select(_ name: String) {
        let row = cell(name)
        XCTAssertTrue(row.waitForExistence(timeout: 15), name)
        row.click()
    }

    func field(_ label: String) -> XCUIElement {
        app.windows.firstMatch.descendants(matching: .any).matching(
            NSPredicate(
                format: "label == %@ AND elementType IN %@", label,
                [
                    XCUIElement.ElementType.textField.rawValue,
                    XCUIElement.ElementType.comboBox.rawValue,
                    XCUIElement.ElementType.datePicker.rawValue,
                ])
        ).firstMatch
    }

    func replace(_ text: String) {
        app.typeKey("a", modifierFlags: .command)
        app.typeText(text)
    }
}

/// Changing rows from the keyboard, on the changes recorded from the server: synthetic mode refuses
/// a change that is not the one the server was sent.
final class AccountEditingTests: AccountEditingUITestCase {
    /// Whether the menu's item can be chosen. The menu is closed again.
    private func offers(_ menu: String, _ item: String) -> Bool {
        app.menuBars.menuBarItems[menu].click()
        let found = self.menu(menu, item)
        XCTAssertTrue(found.waitForExistence(timeout: 5), item)
        defer {
            app.typeKey(.escape, modifierFlags: [])
            app.typeKey(.escape, modifierFlags: [])
        }
        return found.isEnabled
    }

    private func choose(_ menu: String, _ item: String) {
        app.menuBars.menuBarItems[menu].click()
        let found = self.menu(menu, item)
        XCTAssertTrue(found.waitForExistence(timeout: 5) && found.isEnabled, item)
        found.click()
    }

    private func gone(_ element: XCUIElement, _ what: String) {
        wait(what) { !element.exists }
    }

    func testANewRowIsTypedFromTheKeyboard() {
        open("Joint Checking")
        XCTAssertTrue(cell("Alder Studio Rentals").waitForExistence(timeout: 15))
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(field("Payee").waitForExistence(timeout: 5))
        // No name begins like this, so Return and Tab are the row's.
        app.typeText("Fourth Coffee\t")
        // Dining has a Coffee too.
        app.typeText("Coffee (Food & drink)\t")
        // Without a sign it is money out; Tab goes on to the direction, then to the memo.
        app.typeText("4.75\t")
        XCTAssertTrue(
            app.radioGroups["Direction"].exists || app.segmentedControls["Direction"].exists)
        app.typeText("\t")
        XCTAssertTrue(field("Memo").exists)
        app.typeText("\r\r")
        gone(field("Memo"), "the fields are gone")
        XCTAssertTrue(cell("Fourth Coffee").waitForExistence(timeout: 10))
        XCTAssertTrue(cell("-$4.75").exists, "money out")
        wait("it is selected") { status.contains("1 selected") }
        undoIsDimmed()
    }

    func testThePayeeListIsTheSystems() {
        open("Joint Checking")
        XCTAssertTrue(cell("Alder Studio Rentals").waitForExistence(timeout: 15))
        app.typeKey("n", modifierFlags: .command)
        let payee = field("Payee")
        XCTAssertTrue(payee.waitForExistence(timeout: 5))
        app.typeText("Cont")
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
        XCTAssertEqual(payee.value as? String, "Cont", "nothing is put in by itself")
        capture("account-payees")
        // Escape closes the list and keeps the row and what was typed.
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(payee.exists)
        XCTAssertEqual(payee.value as? String, "Cont")
        app.typeText("o")
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(payee.exists, "Return took the name, not the row")
        wait("a whole name") { (payee.value as? String ?? "").count > 5 }
        app.typeKey(.escape, modifierFlags: [])
        gone(payee, "Escape leaves the row")
    }

    func testAManualRowAndACategory() {
        open("Joint Checking")
        select("Wingtip Hardware")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(field("Amount").waitForExistence(timeout: 5))
        field("Amount").click()
        replace("-39.40")
        field("Memo").click()
        replace("Paint")
        capture("account-edit")
        app.typeKey(.return, modifierFlags: [])
        gone(field("Memo"), "saved")
        XCTAssertTrue(cell("-$39.40").waitForExistence(timeout: 10))

        select("SQ *UNKNOWN STAND 9")
        app.typeKey("l", modifierFlags: .command)
        XCTAssertTrue(field("Category or account").waitForExistence(timeout: 5))
        replace("Restaurants")
        app.typeKey(.return, modifierFlags: [])
        gone(field("Category or account"), "the category is saved")
    }

    func testAPostedRowIsReviewed() {
        open("Joint Checking")
        select("Contoso Coffee")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(field("Amount").waitForExistence(timeout: 5))
        field("Amount").click()
        replace("-7.45")
        // The second press of a double Return must not approve what nobody has read.
        app.typeText("\r\r")
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        XCTAssertTrue(sheet.exists, "the review waits to be read")
        XCTAssertTrue(sheet.staticTexts["Account balance changes"].exists)
        capture("account-review")
        app.typeKey(.escape, modifierFlags: [])
        gone(sheet, "the sheet is closed")
        XCTAssertTrue(field("Amount").exists, "what was typed is still there")
        field("Amount").click()
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        // Longer than a double click takes.
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        app.typeKey(.return, modifierFlags: [])
        gone(field("Amount"), "saved")
        XCTAssertTrue(cell("-$7.45").waitForExistence(timeout: 10))
    }

    /// Synthetic mode refuses this category, which was not recorded.
    func testARefusedSaveSaysWhy() {
        open("Joint Checking")
        XCTAssertTrue(cell("Alder Studio Rentals").waitForExistence(timeout: 15))
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(field("Payee").waitForExistence(timeout: 5))
        app.typeText("Fourth Coffee\t")
        app.typeText("Coffee (Dining)\t")
        // Return saves from the direction as from any field.
        app.typeText("4.75\t")
        app.typeKey(.return, modifierFlags: [])
        let problem = app.staticTexts["table.problem"].firstMatch
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        XCTAssertTrue(field("Memo").exists)
        XCTAssertEqual(field("Payee").value as? String, "Fourth Coffee")
        capture("account-refused")
    }

    func testASplitOfThreeLines() {
        open("Joint Checking")
        select("Northwind Grocers")
        app.typeKey("l", modifierFlags: [.command, .option])
        let save = app.buttons["Save Split"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertFalse(save.isEnabled)
        app.buttons["Add Line"].click()
        for (place, (category, amount)) in [
            ("Groceries", "-50.00"), ("Shopping", "-20.00"), ("Coffee (Food & drink)", "-14.12"),
        ].enumerated() {
            field("Line \(place + 1) category or account").click()
            replace(category)
            app.typeKey(.tab, modifierFlags: [])
            field("Line \(place + 1) amount").click()
            replace(amount)
            app.typeKey(.tab, modifierFlags: [])
        }
        wait("the lines add up") { save.isEnabled }
        capture("account-split")
        save.click()
        gone(save, "the split is saved")
        choose("Transaction", "Remove Split…")
        let alert = app.sheets.firstMatch
        XCTAssertTrue(alert.buttons["Keep Split"].waitForExistence(timeout: 5))
        alert.buttons["Remove Split"].click()
        gone(alert, "the split is removed")
        XCTAssertFalse(offers("Transaction", "Remove Split…"))
    }

    func testRecommendationsAreAnswered() {
        open("Joint Checking")
        select("CDR 0042")
        app.typeKey(" ", modifierFlags: [])
        let popover = app.popovers.firstMatch
        XCTAssertTrue(popover.waitForExistence(timeout: 10))
        capture("account-recommendation")
        app.typeKey(.escape, modifierFlags: [])
        gone(popover, "the popover is closed")
        app.typeKey(.return, modifierFlags: .command)
        XCTAssertTrue(cell("Cedar Workshops").waitForExistence(timeout: 10))
        app.typeKey(.escape, modifierFlags: [])
        select("TRB 0043")
        choose("Transaction", "Not This One")
        wait("it is not recommended again") { !offers("Transaction", "Not This One") }
    }

    func testARowIsVoidedRestoredAndDeleted() {
        open("Joint Checking")
        app.menuBars.menuBarItems["View"].click()
        menu("View", "Show Voided").click()
        select("Fabrikam Fuel")
        choose("Transaction", "Void…")
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        sheet.textFields.firstMatch.click()
        app.typeText("Listed twice")
        capture("account-void")
        app.typeKey(.return, modifierFlags: [])
        gone(sheet, "voided")
        choose("Transaction", "Restore")
        wait("it counts again") { offers("Transaction", "Void…") }
        select("Coho Vineyard")
        app.typeKey(.delete, modifierFlags: .command)
        XCTAssertTrue(app.sheets.firstMatch.buttons["Delete"].waitForExistence(timeout: 5))
        app.sheets.firstMatch.buttons["Delete"].click()
        gone(cell("Coho Vineyard"), "deleted")
    }

    func testEveryFieldLineAndChipHasItsWords() throws {
        open("Joint Checking")
        XCTAssertTrue(cell("Alder Studio Rentals").waitForExistence(timeout: 15))
        XCTAssertTrue(line("Recommended match").waitForExistence(timeout: 10))
        select("Northwind Grocers")
        app.typeKey("l", modifierFlags: [.command, .option])
        XCTAssertTrue(app.buttons["Save Split"].waitForExistence(timeout: 10))
        var found: [String] = []
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .elementDetection]) {
            found.append("\($0.compactDescription): \($0.element?.debugDescription ?? "?")")
            return true
        }
        XCTAssertEqual(found.map { String($0.prefix(250)) }, [])
    }
}

/// The fields, the lines and the figures beside the web's, on the synthetic server. Nothing is saved.
final class AccountEditingCaptureTests: AccountEditingUITestCase {
    private func begin(_ row: String, on account: String = "Harbor Checking") {
        open(account, .signedIn)
        select(row)
        // The chart and the summary come after the table.
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 3))
    }

    func testEdit() {
        begin("Wingtip Hardware")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(field("Memo").waitForExistence(timeout: 5))
        capture("account-edit")
    }

    func testNew() {
        begin("Alder Studio Rentals")
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(field("Payee").waitForExistence(timeout: 5))
        capture("account-new")
    }

    func testSplit() {
        begin("Northwind Grocers")
        app.typeKey("l", modifierFlags: [.command, .option])
        XCTAssertTrue(app.buttons["Save Split"].waitForExistence(timeout: 10))
        capture("account-split")
    }

    func testReview() {
        begin("Contoso Coffee")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(field("Amount").waitForExistence(timeout: 5))
        field("Amount").click()
        replace("-7.45")
        capture("account-review") {
            if app.sheets.firstMatch.exists { return }
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 10))
        }
    }

    func testMatch() {
        begin("Example Payroll", on: "Checking")
        capture("account-match") {
            if app.popovers.firstMatch.exists { return }
            app.typeKey(" ", modifierFlags: [])
            XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 10))
        }
    }
}
