import XCTest

final class LotImportTests: TaxUITestCase {
    private var importButton: XCUIElement { sheet.buttons["lots.import"].firstMatch }

    private func openImport() {
        openTax()
        let holding = row("Holding EXTM", in: unsold)
        scrollPage(to: holding)
        holding.click()
        choose("Account", "Holdings", "Import Lots…")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        see(Self.taxable)
        XCTAssertFalse(importButton.isEnabled)
    }

    /// The file's own columns are chosen, the server's preview is seen, and it goes in once.
    func testAFileThroughItsColumnsToTheImport() throws {
        openImport()
        try giveFile("mapped")
        see("Choose the columns for")
        XCTAssertFalse(importButton.isEnabled)
        for (field, column) in [
            ("symbol", "Name"), ("acquired_on", "Opened"), ("quantity", "Held"),
            ("cost_basis", "Paid"), ("sold_on", "Closed"), ("proceeds", "Received"),
        ] {
            pick(column, in: "lots.column.\(field)")
        }
        sheet.buttons["lots.preview"].click()
        XCTAssertTrue(element("lots.plan").waitForExistence(timeout: 10))
        see("Lots as of Dec 26, 2026")
        wait("it can go in") { importButton.isEnabled && importButton.label == "Import" }

        // Neither key imports.
        app.typeKey(.return, modifierFlags: [])
        app.typeKey(.enter, modifierFlags: [])
        pause(1)
        XCTAssertFalse(element("lots.outcome").exists)
        XCTAssertTrue(importButton.isEnabled)

        importButton.click()
        XCTAssertTrue(element("lots.outcome").waitForExistence(timeout: 10))
        see("Imported: ")
        // It is not offered again.
        XCTAssertFalse(importButton.exists)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        // And is not undone with a key.
        app.menuBars.menuBarItems["Edit"].click()
        XCTAssertFalse(app.menuBars.menuItems["Undo"].isEnabled)
        app.typeKey(.escape, modifierFlags: [])
    }

    /// What the server refuses says why, and the rest goes in.
    func testTheRestIsImported() throws {
        openImport()
        try giveFile("lots")
        XCTAssertTrue(element("lots.plan").waitForExistence(timeout: 10))
        XCTAssertTrue(element("lots.reason").exists)
        // Folding the first brings the second into view.
        for holding in ["EXIN", "EXOL"] {
            let fold = sheet.buttons["Hide why \(holding) is refused"].firstMatch
            XCTAssertTrue(fold.waitForExistence(timeout: 5), holding)
            fold.click()
        }
        XCTAssertTrue(sheet.buttons["Show why EXOL is refused"].waitForExistence(timeout: 5))
        wait("the rest") { importButton.label == "Import the Rest" }
        importButton.click()
        see("Skipped EXIN, EXOL.")
        sheet.buttons["lots.done"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        // The page has what the import changed.
        wait("the imported sale") { row("Sold Nov 6, 2026", in: sold).exists }
    }

    func testTheDatesAreAsked() throws {
        openImport()
        try giveFile("dates")
        see("date order")
        XCTAssertFalse(importButton.isEnabled)
        pick("DD/MM/YYYY", in: "lots.dates")
        XCTAssertTrue(element("lots.plan").waitForExistence(timeout: 10))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    }

    /// The whole sheet without the pointer. Import has no key of its own, so Tab reaches it and
    /// Space presses it; Return does nothing even there.
    func testImportingFromTheKeyboard() throws {
        openImport()
        try giveFileByKey("dates")
        see("date order")
        pickDatesByKey("DD")
        XCTAssertTrue(element("lots.plan").waitForExistence(timeout: 10))
        // The choice is kept for the next file, whose own dates need none.
        pickDatesByKey("Detect")
        see("date order")

        try giveFileByKey("lots")
        wait("the rest") { importButton.isEnabled && importButton.label == "Import the Rest" }
        tab(to: importButton)
        app.typeKey(.return, modifierFlags: [])
        pause(1)
        XCTAssertFalse(element("lots.outcome").exists)
        XCTAssertTrue(importButton.isEnabled)
        app.typeKey(" ", modifierFlags: [])
        see("Skipped EXIN, EXOL.")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    }

    private func pickDatesByKey(_ start: String) {
        tab(to: sheet.popUpButtons["lots.dates"].firstMatch)
        app.typeKey(" ", modifierFlags: [])
        app.typeText(start)
        app.typeKey(.return, modifierFlags: [])
    }

    private func giveFileByKey(_ name: String) throws {
        tab(to: sheet.buttons["lots.file"].firstMatch)
        app.typeKey(" ", modifierFlags: [])
        chooseInPanel(try file(name).path, button: "Choose")
    }
}
