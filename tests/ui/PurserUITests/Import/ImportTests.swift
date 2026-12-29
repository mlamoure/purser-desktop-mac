import XCTest

/// Import from a file to its result, on recorded files.
final class ImportTests: ImportUITestCase {
    // MARK: Each kind of file

    /// The whole of it from the keyboard: the command, the panel, a pop-up, and each step.
    func testACSVFileFromTheKeyboardAlone() throws {
        launch(.synthetic)
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15))
        app.typeKey("i", modifierFlags: [.command, .shift])
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        chooseInPanel(try file("Example Bank export.csv"))

        // One account, which the file does not name.
        see("The file names no account. Choose where its rows go.")
        XCTAssertFalse(window.buttons["Continue"].isEnabled)
        app.typeKey(" ", modifierFlags: [])
        let savings = app.menuItems["Savings"]
        XCTAssertTrue(savings.waitForExistence(timeout: 5), "Space opens the row's pop-up")
        app.typeText("Savings")
        app.typeKey(.return, modifierFlags: [])
        wait("it is counted") { self.window.buttons["Continue"].isEnabled }
        app.typeKey(.return, modifierFlags: [])
        see("3 new transactions from Dec 1, 2026 to Dec 4, 2026 into 1 account")
        // Back and forward again.
        app.typeKey("[", modifierFlags: .command)
        see("The file names no account.")
        app.typeKey("]", modifierFlags: .command)
        see("One step: if anything fails, nothing is imported.")
        // Return goes on, and never imports.
        app.typeKey(.return, modifierFlags: [])
        wait("Import can be pressed") { self.window.buttons["Import 3 Transactions"].isEnabled }
        app.typeKey(.return, modifierFlags: .command)
        see("Imported 3 new transactions")

        app.menuBars.menuBarItems["Edit"].click()
        XCTAssertFalse(app.menuBars.menuItems["Undo"].isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(window.waitForNonExistence(timeout: 5), "Done closes the window")
    }

    func testAQIFFileWithACategoryThatCannotBePlaced() throws {
        try start("Household.qif")
        see("Place the category under Can't be placed to go on.")
        XCTAssertFalse(window.buttons["Continue"].isEnabled)
        placeTheOddCategory()
        press("Continue")
        see("10 new transactions")
        see("2 rows the file never marked cleared.")
        press("Import 10 Transactions")
        see("Imported 10 new transactions")
        see("2 accounts and 1 category were created.")
        // What to do next opens in the main window.
        follow("Categorize 1 transaction that came without a category")
        wait("Needs attention") { self.isInFront("Needs attention") }
    }

    func testAQuickenFileToItsResult() throws {
        try start("Household.quicken")
        see("Your bank feed starts Dec 23, 2026.")
        XCTAssertFalse(window.buttons["Continue"].isEnabled, "an account is not placed")
        decideTheHousehold()
        XCTAssertFalse(window.buttons["Continue"].isEnabled, "a security has no symbol")
        nameThePlanFund()
        see("Read this first: Everyday Checking may get some months twice")
        goByTheOverlaps()
        press("Import 57 Transactions")
        see("Imported 57 new transactions")
        see("5 accounts match Quicken's balance at every year end.")
        see("Coin Jar. Left open: it holds $18.40")
        follow("Open Register of Everyday Checking")
        wait("the register") { self.isInFront("Everyday Checking") }
    }

    func testColumnsNobodyKnowsAreChosen() throws {
        try start("Card export.csv")
        see("Unrecognized CSV layout")
        let use = window.buttons["Use These Columns"]
        XCTAssertFalse(use.isEnabled)
        for (field, column) in [("Date", "When"), ("Amount", "How Much"), ("Payee", "Where")] {
            let popUp = window.popUpButtons["\(field) (required)"]
            popUp.click()
            popUp.menuItems[column].click()
        }
        press("Use These Columns")
        see("The file names no account. Choose where its rows go.")
    }

    // MARK: What stands in the way

    func testAnAccountIsNamedAnew() throws {
        try start("Example Bank export.csv")
        send("The file's rows", to: "Create New Account with a Name…")
        XCTAssertFalse(window.buttons["Continue"].isEnabled)
        let name = window.textFields["New account's name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.click()
        name.typeText("Example Bank")
        press("Continue")
        see("New accounts: Example Bank.")
    }

    func testTheSameFileTwice() throws {
        try start("Example Bank export.csv")
        send("The file's rows", to: "Savings")
        press("Continue")
        press("Import 3 Transactions")
        see("Imported 3 new transactions")
        press("Import Another File…")
        chooseInPanel(try file("Example Bank export.csv"))
        send("The file's rows", to: "Savings")
        press("Continue")
        see("Nothing new in this file")
        see("All 3 transactions are already in Purser.")
        XCTAssertFalse(
            window.buttons.matching(NSPredicate(format: "title BEGINSWITH 'Import '")).firstMatch
                .exists)
        press("Done")
        XCTAssertTrue(window.waitForNonExistence(timeout: 5), "nothing is lost, so nothing asks")
    }

    func testAMemberLeavesHoldingsOut() throws {
        try start("Member.quicken", scene: "member")
        see("Only an admin can create accounts whose holdings are entered by hand.")
        XCTAssertEqual(popUp("Brokerage Two").value as? String, "Leave Out")
        press("Continue")
        see("Investment accounts left out: Brokerage Two.")
        press("Import 3 Transactions")
        see("Imported 3 new transactions")
    }

    /// The answer to the import is lost. Purser is asked what it has, and nothing is sent again.
    func testALostAnswerIsReadBack() throws {
        try start("Example Bank export.csv", scene: "lost-import")
        send("The file's rows", to: "Savings")
        press("Continue")
        press("Import 3 Transactions")
        see("The import went in")
        XCTAssertFalse(window.buttons["Import 3 Transactions"].exists)
    }

    // MARK: The window

    func testAFileDroppedOnAMainWindow() throws {
        let file = try file("Example Bank export.csv")
        launch(.synthetic)
        let main = app.windows.firstMatch
        XCTAssertTrue(main.waitForExistence(timeout: 15))
        NSWorkspace.shared.activateFileViewerSelecting([file])
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        let icon = finder.windows.firstMatch.descendants(matching: .any).matching(
            .words("Example Bank export", atStart: true)
        ).firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 15), finder.debugDescription)
        defer { finder.typeKey("w", modifierFlags: .command) }
        // Onto the part of the main window that Finder's does not cover.
        let covered = finder.windows.firstMatch.frame
        let frame = main.frame
        let spot = [
            CGPoint(x: frame.maxX - 40, y: frame.maxY - 60),
            CGPoint(x: frame.minX + 40, y: frame.maxY - 60),
            CGPoint(x: frame.maxX - 40, y: frame.minY + 120),
        ].first { !covered.insetBy(dx: -10, dy: -10).contains($0) }
        let target = try XCTUnwrap(spot, "Finder's window covers the main window")
        icon.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click(
            forDuration: 1,
            thenDragTo: main.coordinate(withNormalizedOffset: .zero).withOffset(
                CGVector(dx: target.x - frame.minX, dy: target.y - frame.minY)))
        XCTAssertTrue(window.waitForExistence(timeout: 10), "the drop opened no window")
        see("The file names no account. Choose where its rows go.")
    }

    func testClosingAnUnfinishedImportAsks() throws {
        try start("Example Bank export.csv")
        see("The file names no account.")
        app.typeKey("w", modifierFlags: .command)
        let act = window.buttons["Close Without Importing"]
        XCTAssertTrue(act.waitForExistence(timeout: 5))
        // Return is Cancel: the choices would be gone.
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(act.waitForNonExistence(timeout: 5))
        // So does quitting, and the app goes on after Cancel.
        app.typeKey("q", modifierFlags: .command)
        let quit = window.buttons["Quit Without Importing"]
        XCTAssertTrue(quit.waitForExistence(timeout: 5))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(quit.waitForNonExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(act.waitForExistence(timeout: 5))
        act.click()
        XCTAssertTrue(window.waitForNonExistence(timeout: 5))
    }

    func testPastedText() throws {
        startWithoutAFile()
        press("Paste Text…")
        let text = window.textViews["QIF or CSV text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertFalse(window.buttons["Use This Text"].isEnabled)
        text.click()
        app.typeText("nothing,of,this")
        app.typeKey(.return, modifierFlags: .command)
        // The synthetic data knows only its own files, and says so.
        see("This file cannot be imported as it is")
        see("Pasted CSV")
    }

    func testNamesForAssistiveApps() throws {
        try start("Household.quicken")
        see("7 accounts, 3 need you")
        XCTAssertTrue(
            window.outlines["Accounts"].cells.matching(
                NSPredicate(format: "label BEGINSWITH 'Old Savings, SAVINGS'")
            ).firstMatch.exists)
        try auditNames()
        decideTheHousehold()
        try auditNames()
        nameThePlanFund()
        try auditNames()
    }

    // MARK: Pictures

    func testCaptureFile() {
        startWithoutAFile()
        // The triangle itself: the words beside it are part of the same element.
        window.disclosureTriangles.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: 27, dy: 8)).click()
        see("Quit Quicken.")
        capture("import")
    }

    func testCaptureRefused() throws {
        try start("Notes.quicken")
        see("This is not a Quicken for Mac data file")
        capture("import-refused")
    }

    func testCaptureColumns() throws {
        try start("Card export.csv")
        see("Unrecognized CSV layout")
        capture("import-columns")
    }

    func testCaptureAccounts() throws {
        try start("Household.quicken")
        see("7 accounts, 3 need you")
        capture("import-accounts")
    }

    func testCaptureCategories() throws {
        try start("Household.qif")
        see("6 categories in the file")
        capture("import-categories")
    }

    func testCaptureInvestments() throws {
        try start("Household.quicken")
        decideTheHousehold()
        see("Securities with no ticker")
        capture("import-investments")
    }

    func testCaptureReview() throws {
        try start("Household.quicken")
        decideTheHousehold()
        nameThePlanFund()
        capture("import-review")
    }

    func testCaptureNothingNew() throws {
        try start("Example Bank export.csv")
        send("The file's rows", to: "Savings")
        press("Continue")
        press("Import 3 Transactions")
        press("Import Another File…")
        chooseInPanel(try file("Example Bank export.csv"))
        send("The file's rows", to: "Savings")
        press("Continue")
        see("Nothing new in this file")
        capture("import-nothing-new")
    }

    func testCaptureResult() throws {
        try start("Household.quicken")
        decideTheHousehold()
        nameThePlanFund()
        goByTheOverlaps()
        press("Import 57 Transactions")
        see("Imported 57 new transactions")
        capture("import-result")
    }
}
