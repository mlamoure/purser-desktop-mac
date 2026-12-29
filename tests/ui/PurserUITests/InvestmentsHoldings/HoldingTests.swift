import XCTest

final class HoldingTests: InvestmentsUITestCase {
    /// A lot is read and a closed one voided from the keyboard.
    func testALotAndAClosedLot() throws {
        openHolding("EXTM", in: Self.plan)
        try auditNames()
        let lot = row("Acquired Jul 9, 2024", in: lots)
        scroll(to: lot)
        lot.click()
        app.typeKey(" ", modifierFlags: [])
        let popover = app.popovers.firstMatch
        XCTAssertTrue(popover.waitForExistence(timeout: 10))
        XCTAssertTrue(popover.staticTexts["How it opened"].exists)
        app.typeKey(.escape, modifierFlags: [])
        wait("closed") { !popover.exists }

        choose("Account", "Holdings", "Show Closed Lots")
        XCTAssertTrue(closedLots.waitForExistence(timeout: 10))
        let sold = row("Acquired Mar 1, 2026", in: closedLots)
        XCTAssertTrue(sold.waitForExistence(timeout: 10))
        scroll(to: sold)
        sold.click()
        choose("Account", "Holdings", "Void Closed Lot…")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        // Return cancels what cannot be taken back.
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertFalse(sold.label.contains("Voided"))
        choose("Account", "Holdings", "Void Closed Lot…")
        sheet.buttons["Void"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        wait("voided") { sold.label.localizedCaseInsensitiveContains("voided") }
    }

    func testAnAwardIsRenamedInPlace() {
        openHolding("EXCO", in: "Stock Plan")
        let rename = window.links.matching(NSPredicate(format: "label BEGINSWITH 'Rename '"))
            .firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 10))
        scroll(to: rename)
        rename.click()
        let field = window.textFields["name.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.typeKey("a", modifierFlags: .command)
        app.typeText("Welcome grant\r")
        XCTAssertTrue(text("Welcome grant").waitForExistence(timeout: 10))
    }
}
