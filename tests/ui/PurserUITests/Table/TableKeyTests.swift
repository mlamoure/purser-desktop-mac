import AppKit
import XCTest

/// Every key of a table (DESIGN.md §9), on a register read by the page and on an outline.
final class TableKeyTests: TableUITestCase {
    func testArrowsMoveAndExtendAfterAClick() {
        open("register")
        // A click must give the table the keyboard, not only select the row.
        cell("Harbor Market").click()
        expect(said, "Selected t0")
        key(.downArrow)
        key(.downArrow)
        expect(said, "Selected t2")
        key(.upArrow)
        expect(said, "Selected t1")
        key(.downArrow, .shift)
        expect(said, "Selected t1 t2")
        expect(status, "40 transactions · 2 selected · -$26.09")
    }

    func testTypingJumpsToARow() {
        open("register")
        cell("Harbor Market").click()
        app.typeText("woodg")
        expect(said, "Selected t5")
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1.5))
        // The space belongs to the words, and is not the preview's.
        app.typeText("blue y")
        expect(said, "Selected t12")
        XCTAssertFalse(app.staticTexts["gallery.preview"].exists)
    }

    func testReturnEditsTabMovesReturnSaves() {
        open("register")
        cell("Fourth Coffee").click()
        key(.return)
        let payee = app.textFields["edit.payee"]
        XCTAssertTrue(payee.waitForExistence(timeout: 5))
        app.typeText("Harbor Bakery")
        XCTAssertEqual(payee.value as? String, "Harbor Bakery")
        key(.tab)
        app.typeText("Coffee beans")
        XCTAssertEqual(app.textFields["edit.category"].value as? String, "Coffee beans")
        key(.tab)
        key(.tab)
        app.typeText("Two bags")
        XCTAssertEqual(app.textFields["edit.memo"].value as? String, "Two bags")
        key(.return)
        expect(said, "Saved t1")
        XCTAssertTrue(payee.waitForNonExistence(timeout: 5))
        XCTAssertTrue(cell("Harbor Bakery").exists)
        // The keyboard is the table's again.
        key(.downArrow)
        expect(said, "Selected t2")
    }

    func testEscapeRestores() {
        open("register")
        cell("Fourth Coffee").click()
        key(.return)
        let payee = app.textFields["edit.payee"]
        XCTAssertTrue(payee.waitForExistence(timeout: 5))
        app.typeText("Something else")
        key(.escape)
        XCTAssertTrue(payee.waitForNonExistence(timeout: 5))
        XCTAssertTrue(cell("Fourth Coffee").exists)
        XCTAssertFalse(cell("Something else").exists)
        key(.downArrow)
        expect(said, "Selected t2")
    }

    func testARefusedSaveKeepsTheFields() {
        open("register")
        cell("Fourth Coffee").click()
        key(.return)
        XCTAssertTrue(app.textFields["edit.payee"].waitForExistence(timeout: 5))
        app.typeText("refuse")
        key(.return)
        let problem = app.staticTexts["table.problem"]
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        XCTAssertEqual(problem.value as? String, "The date is in a closed period.")
        XCTAssertEqual(app.textFields["edit.payee"].value as? String, "refuse")
        app.typeText("allowed")
        key(.return)
        expect(said, "Saved t1")
    }

    func testAnUpdateDuringAnEditLeavesTheFieldsAlone() {
        open("register")
        cell("Northwind Power").click()
        key(.return)
        let payee = app.textFields["edit.payee"]
        XCTAssertTrue(payee.waitForExistence(timeout: 5))
        app.typeText("Half typed")
        app.buttons["Change Row"].click()
        app.buttons["Add Row"].click()
        XCTAssertEqual(payee.value as? String, "Half typed")
        payee.click()
        key(.escape)
        XCTAssertTrue(cell("Changed by the server").waitForExistence(timeout: 5))
        XCTAssertTrue(cell("Just added").exists)
        expect(status, "41 transactions · 1 selected · -$16.73")
    }

    func testSpacePreviewsAndEscapeCloses() {
        open("register")
        cell("Fourth Coffee").click()
        key(.space)
        let preview = app.staticTexts["gallery.preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertEqual(preview.value as? String, "Preview of Fourth Coffee")
        key(.escape)
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
        key(.space)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        key(.space)
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
    }

    func testRightAndLeftOpenAndCloseASplit() {
        open("splits")
        cell("Harbor Market").click()
        let lines = table.outlineRows.count
        key(.rightArrow)
        XCTAssertTrue(cell("Coffee").waitForExistence(timeout: 5))
        XCTAssertEqual(table.outlineRows.count, lines + 3)
        key(.downArrow)
        expect(said, "Selected t0.0")
        key(.upArrow)
        key(.leftArrow)
        expect("\(table.outlineRows.count)", "\(lines)")
    }

    func testCopyTakesTheSelectionAsTabSeparatedText() {
        open("register")
        cell("Fourth Coffee").click()
        key(.downArrow, .shift)
        app.typeKey("c", modifierFlags: .command)
        expect(
            NSPasteboard.general.string(forType: .string) ?? "",
            "Not cleared\t2025-07-09\tFourth Coffee\tCoffee\t-9.36\n"
                + "Not cleared\t2025-07-09\tNorthwind Power\tUtilities\t-16.73")
    }

    func testSelectAllCountsRowsThatAreNotReadYet() {
        open("register", rows: 300)
        cell("Harbor Market").click()
        app.typeKey("a", modifierFlags: .command)
        XCTAssertTrue(status.hasPrefix("300 transactions · 300 selected"), status)
    }
}
