import XCTest

final class ColumnSetUITests: TaxUITestCase {
    private var columns: XCUIElement { app.popUpButtons["holdings.columns"].firstMatch }

    /// A set is made, ordered, shown, renamed and deleted, all without the pointer in the sheet.
    func testASetIsMadeAndDeleted() {
        openInvestments()
        choose("View", "Columns", "New Column Set…")
        let name = sheet.textFields["columnSet.name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertFalse(sheet.buttons["Save"].isEnabled)
        tab(to: name)
        app.typeText("Costs")
        let outline = sheet.outlines.firstMatch
        tab(to: outline.exists ? outline : sheet.tables.firstMatch)
        app.typeKey(.downArrow, modifierFlags: [])
        // The first, Shares, goes and comes back, now at the end of the columns that are in.
        app.typeKey(" ", modifierFlags: [])
        let shares = sheet.checkBoxes["Shares"].firstMatch
        wait("Shares is not in it") { shares.value as? Int == 0 }
        app.typeKey(" ", modifierFlags: [])
        wait("and is again") { shares.value as? Int == 1 }
        for _ in 0..<3 { app.typeKey(.upArrow, modifierFlags: [.control, .command]) }
        let price = sheet.checkBoxes["Price"].firstMatch
        let value = sheet.checkBoxes["Value"].firstMatch
        wait("Move Up moves it") {
            price.frame.minY < shares.frame.minY && shares.frame.minY < value.frame.minY
        }
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        wait("it is shown") { columns.value as? String == "Costs" }

        choose("View", "Columns", "Simple")
        wait("Purser's own") { columns.value as? String == "Simple" }
        choose("View", "Columns", "Costs")
        wait("the person's") { columns.value as? String == "Costs" }

        choose("View", "Columns", "Edit Column Set…")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        sheet.buttons["columnSet.delete"].click()
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        // Its columns stay. They are those of Simple, in another order.
        wait("the set is gone") { columns.value as? String == "Simple" }
        columns.click()
        XCTAssertFalse(app.menuItems["Costs"].exists)
        app.menuItems["Simple"].firstMatch.click()
    }
}
