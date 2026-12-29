import PDFKit
import XCTest

/// Print…, Page Setup… and Export… with the system's own panels.
final class PrintTests: PurserUITestCase {
    private var window: XCUIElement { app.windows.firstMatch }
    private var sheet: XCUIElement { window.sheets.firstMatch }

    /// The page's own table: the sidebar is an outline too.
    private func open(_ page: String) -> XCUIElement {
        // The system's search for a sheet asks every row there is.
        launch(.synthetic, page: page, environment: ["PURSER_SYNTHETIC_ROWS": "40"])
        let table = window.outlines[page]
        XCTAssertTrue(table.outlineRows.element(boundBy: 3).waitForExistence(timeout: 20), page)
        return table
    }

    private func isEnabled(_ title: String) -> Bool {
        let menu = app.menuBars.menuBarItems["File"]
        menu.click()
        defer { app.typeKey(.escape, modifierFlags: []) }
        return menu.menuItems[title].isEnabled
    }

    /// The panel has Purser's choices, its preview follows them, and Escape prints nothing.
    func testThePrintPanelOffersRowsAndMemos() {
        open("transactions").outlineRows.element(boundBy: 2).click()
        app.typeKey("p", modifierFlags: .command)
        XCTAssertTrue(sheet.waitForExistence(timeout: 20))
        allowPrinters()
        let selected = sheet.radioButtons["Selected Rows"]
        XCTAssertTrue(selected.waitForExistence(timeout: 20), sheet.debugDescription)
        XCTAssertEqual(sheet.radioButtons["All Rows"].value as? Int, 1)
        XCTAssertTrue(sheet.checkBoxes["Show Memos"].exists)
        selected.click()
        XCTAssertEqual(selected.value as? Int, 1)
        capture("print")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        XCTAssertTrue(isEnabled("Print…"))
    }

    /// The panel's own PDF button: the file has the rows that were chosen in the panel, and the page
    /// is as large as the paper allows.
    func testSaveAsPDFFillsThePaper() throws {
        open("transactions").outlineRows.element(boundBy: 2).click()
        app.typeKey("p", modifierFlags: .command)
        XCTAssertTrue(sheet.waitForExistence(timeout: 20))
        allowPrinters()
        let selected = sheet.radioButtons["Selected Rows"]
        XCTAssertTrue(selected.waitForExistence(timeout: 20), sheet.debugDescription)
        selected.click()
        let pdf = sheet.descendants(matching: .any).matching(
            NSPredicate(format: "label == 'PDF' OR title == 'PDF'")
        ).firstMatch
        XCTAssertTrue(pdf.waitForExistence(timeout: 10), sheet.debugDescription)
        // Its left part saves; the arrow at its right opens the menu.
        pdf.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).click()
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 10), app.debugDescription)
        let name = "purser-print-\(UUID().uuidString.prefix(8))"
        app.typeKey("g", modifierFlags: [.command, .shift])
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        app.typeText("/Users/Shared/")
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        app.typeKey(.return, modifierFlags: [])
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        let field = app.textFields["saveAsNameTextField"].firstMatch
        field.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText(name)
        // The print panel behind it has a Save button too.
        app.typeKey(.return, modifierFlags: [])
        let file = URL(filePath: "/Users/Shared/\(name).pdf")
        let end = Date(timeIntervalSinceNow: 20)
        while PDFDocument(url: file) == nil, Date() < end {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        }
        let document = try XCTUnwrap(PDFDocument(url: file), "no PDF was saved")
        let kept = XCTAttachment(
            data: try Data(contentsOf: file), uniformTypeIdentifier: "com.adobe.pdf")
        kept.name = "save-as-pdf"
        kept.lifetime = .keepAlways
        add(kept)
        XCTAssertEqual(document.pageCount, 1)
        XCTAssertFalse(document.findString("Total of 1 transaction").isEmpty)
        let page = try XCTUnwrap(document.page(at: 0))
        let paper = page.bounds(for: .mediaBox)
        func place(_ words: String) throws -> CGRect {
            try XCTUnwrap(document.findString(words).first, words).bounds(for: page)
        }
        let title = try place("Transactions")
        let foot = try place("Page 1 of")
        XCTAssertEqual(title.minX, 36, accuracy: 3)
        XCTAssertEqual(paper.maxY - title.maxY, 38, accuracy: 6)
        XCTAssertEqual(foot.minY, 37, accuracy: 6)
    }

    func testPageSetupIsASheetOfTheWindow() {
        _ = open("accounts")
        app.typeKey("p", modifierFlags: [.command, .shift])
        XCTAssertTrue(sheet.waitForExistence(timeout: 20))
        XCTAssertTrue(sheet.buttons["OK"].exists)
        sheet.buttons["OK"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
    }

    /// The save panel suggests the page's name, and the file is written where it says.
    func testExportSuggestsANameAndWritesTheFile() {
        _ = open("accounts")
        app.typeKey("e", modifierFlags: [.command, .shift])
        let save = sheet.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 20))
        let field = sheet.textFields["saveAsNameTextField"]
        XCTAssertTrue((field.value as? String)?.hasPrefix("Accounts") == true)
        app.typeKey("a", modifierFlags: .command)
        app.typeText("purser-accounts-\(UUID().uuidString.prefix(8))")
        save.click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        XCTAssertEqual(app.sheets.count, 0, "no alert")
        XCTAssertTrue(isEnabled("Export…"))
    }

    /// The panel looks for printers, for which the system asks once.
    private func allowPrinters() {
        let asks = XCUIApplication(bundleIdentifier: "com.apple.UserNotificationCenter")
        let allow = asks.buttons["Allow"]
        if allow.waitForExistence(timeout: 5) { allow.click() }
    }

    // MARK: The views of investments

    /// Shows a view of Investments, whose three commands can be chosen, and opens the print panel.
    private func printInvestments(_ view: String) {
        launch(.synthetic, page: "investments", scene: "investments-tax")
        XCTAssertTrue(window.waitForExistence(timeout: 20))
        // The toolbar of a window this size has the views in its overflow menu.
        let menu = app.menuBars.menuBarItems["View"]
        menu.click()
        // Columns has sets of the same names.
        let choice = menu.menuItems["view.\(view.lowercased())"].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 20), view)
        choice.click()
        let end = Date(timeIntervalSinceNow: 20)
        while !isEnabled("Print…"), Date() < end {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
        }
        for title in ["Export…", "Page Setup…", "Print…"] {
            XCTAssertTrue(isEnabled(title), "\(title) of \(view)")
        }
        app.typeKey("p", modifierFlags: .command)
        XCTAssertTrue(sheet.waitForExistence(timeout: 20))
        allowPrinters()
        XCTAssertTrue(
            sheet.radioButtons["All Rows"].waitForExistence(timeout: 20)
                || sheet.buttons["Cancel"].exists, sheet.debugDescription)
        capture("print \(view)")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
    }

    /// What Export… suggests to call the file. A view with two tables asks which one.
    private func expectExport(_ name: String, tables: [String]) {
        app.typeKey("e", modifierFlags: [.command, .shift])
        XCTAssertTrue(sheet.buttons["Save"].waitForExistence(timeout: 20))
        let field = sheet.textFields["saveAsNameTextField"]
        XCTAssertTrue((field.value as? String)?.hasPrefix(name) == true, "\(field.value ?? "")")
        if let first = tables.first {
            let choice = sheet.popUpButtons.matching(NSPredicate(format: "value == %@", first))
                .firstMatch
            XCTAssertTrue(choice.exists, sheet.debugDescription)
            choice.click()
            for table in tables { XCTAssertTrue(choice.menuItems[table].exists, table) }
            app.typeKey(.escape, modifierFlags: [])
        }
        capture("export \(name)")
        sheet.buttons["Cancel"].firstMatch.click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
    }

    func testPerformanceIsPrintedAndExported() {
        printInvestments("Performance")
        expectExport(
            "Performance", tables: ["Where the Change Came From", "Who Did the Work by Account"])
    }

    func testAllocationIsPrintedAndExported() {
        printInvestments("Allocation")
        expectExport("Allocation", tables: ["Asset Mix", "Where Each Class Sits · By tax type"])
    }

    /// Its file is the server's own, with every sale of the year.
    func testTaxIsPrintedAndExportsTheServersFile() {
        printInvestments("Tax")
        expectExport("purser-sales-2026", tables: [])
    }

    func testTheCommandsAreDimmedWithoutATable() {
        launch(.synthetic, page: "attention")
        XCTAssertTrue(window.waitForExistence(timeout: 20))
        for title in ["Export…", "Page Setup…", "Print…"] {
            XCTAssertFalse(isEnabled(title), title)
        }
    }
}
