import XCTest

/// What the pointer does in a table, and the commands of its headers and menus.
final class TablePointerTests: TableUITestCase {
    func testARightClickOutsideTheSelectionLeavesIt() {
        open("register")
        cell("Harbor Market").click()
        expect(said, "Selected t0")
        cell("Northwind Power").rightClick()
        expect(said, "Menu for t2")
        XCTAssertTrue(app.menuItems["Mark as Cleared"].exists)
        key(.escape)
        XCTAssertTrue(status.contains("1 selected · +$2,500.00"), status)
        cell("Harbor Market").rightClick()
        expect(said, "Menu for t0")
        key(.escape)
    }

    func testMoreOpensTheMenuOfTheSelectedRow() {
        open("register")
        cell("Fourth Coffee").click()
        let more = table.buttons["More Actions"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.click()
        expect(said, "Menu for t1")
        XCTAssertTrue(app.menuItems["Show History"].waitForExistence(timeout: 5))
        key(.escape)
    }

    func testTheSignIsAButtonAndLeavesTheSelection() {
        open("register")
        cell("Harbor Market").click()
        expect(said, "Selected t0")
        row(0).buttons["Not cleared"].click()
        expect(said, "Cleared t0")
        XCTAssertTrue(row(0).buttons["Cleared"].waitForExistence(timeout: 5))
    }

    func testAHeaderSortsAndReverses() {
        open("register")
        XCTAssertTrue(cell("Harbor Market").waitForExistence(timeout: 5))
        let payee = table.buttons["Payee"].firstMatch
        payee.click()
        expect(said, "Sort payee up")
        XCTAssertTrue(cell("Adventure Cycles").waitForExistence(timeout: 5))
        payee.click()
        expect(said, "Sort payee down")
        XCTAssertTrue(cell("Woodgrove Books").waitForExistence(timeout: 5))
    }

    func testTheViewMenuHidesAColumnAndTheNextStartRemembers() {
        open("register", keep: true)
        cell("Harbor Market").click()
        let columns = app.menuBars.menuItems["Columns"]
        func choose(_ title: String) {
            app.menuBars.menuBarItems["View"].click()
            columns.click()
            columns.menuItems[title].click()
        }
        choose("Category")
        XCTAssertTrue(table.buttons["Category"].waitForNonExistence(timeout: 5))
        app.terminate()
        open("register", keep: true)
        XCTAssertTrue(table.buttons["Payee"].waitForExistence(timeout: 5))
        XCTAssertFalse(table.buttons["Category"].exists)
        cell("Harbor Market").click()
        choose("Category")
        XCTAssertTrue(table.buttons["Category"].waitForExistence(timeout: 5))
    }

    /// A drag that starts outside the selection selects; one that starts on it takes the rows along.
    func testDragSelectsAndASelectedRowDragsOut() {
        open("register")
        let from = cell("Fourth Coffee")
        from.click()
        cell("City Water").click()
        expect(said, "Selected t4")
        // It selects and does not drag, from the row that was pressed, however quick the hand is.
        for pause in [0.1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] {
            from.click(forDuration: pause, thenDragTo: cell("Blue Yonder Travel"))
            expect(said, "Selected t1 t2 t3")
            cell("City Water").click()
            expect(said, "Selected t4")
        }
        from.click(forDuration: 0.1, thenDragTo: cell("Blue Yonder Travel"))
        expect(said, "Selected t1 t2 t3")
        // A click on one of several selected rows selects it alone only once it cannot be the first
        // of a double click; a click before that would be undone by it.
        from.click()
        expect(said, "Selected t1")
        XCUIElement.perform(withKeyModifiers: .shift) { cell("Blue Yonder Travel").click() }
        expect(said, "Selected t1 t2 t3")
        // Over the same rows again, now selected: they are dragged and stay selected.
        from.click(forDuration: 0.4, thenDragTo: cell("City Water"))
        expect(said, "Selected t1 t2 t3")
        XCTAssertTrue(status.contains("3 selected"), status)
    }

    /// AppKit's own elements stand for the rows, so the sentence is the naming cell's.
    func testVoiceOverFindsARowsSentenceAndEveryFieldOfAnEdit() {
        open("register")
        XCTAssertTrue(cell("Harbor Market").waitForExistence(timeout: 5))
        XCTAssertTrue(table.cells["Harbor Market, +$2,500.00, 2025-07-09, Groceries"].exists)
        cell("Fourth Coffee").click()
        key(.return)
        XCTAssertTrue(row(1).textFields["edit.payee"].waitForExistence(timeout: 5))
        XCTAssertTrue(row(1).textFields["edit.memo"].exists)
    }
}

/// The pictures of the gallery; scripts/capture runs them.
final class TableCaptureTests: TableUITestCase {
    func testStates() {
        open("states")
        XCTAssertTrue(app.staticTexts["table.problem"].waitForExistence(timeout: 10))
        capture("table")
    }

    func testRegister() {
        open("register")
        cell("Fourth Coffee").click()
        capture("table-register")
    }
}
