import XCTest

final class TaxTests: TaxUITestCase {
    /// The year in the toolbar, what is not sold yet in its three views, and a holding's lots.
    func testYearAndViews() {
        openTax()
        // Every table has a name, and every control says what it is.
        for (table, name) in [
            (turning, "Turning Long-Term Soon"), (unsold, "Not Sold Yet"), (sold, "Sold"),
        ] {
            XCTAssertTrue(table.waitForExistence(timeout: 10), name)
            XCTAssertEqual(table.label, name)
        }
        see("Left out: Retirement Plan (tax-deferred)")
        see("Purser estimates no tax. File from your broker's 1099-B.")

        XCTAssertTrue(text("Sold in 2026").exists)
        pickYear("2025")
        see("Sold in 2025")
        wait("one sale of 2025") {
            row("Sold Nov 21, 2025", in: sold).exists
        }
        XCTAssertFalse(text("Sold in 2026").exists)
        pickYear("2026")
        see("Sold in 2026")

        let views = element("tax.view")
        views.radioButtons["By Lot"].firstMatch.click()
        wait("its lots, flat") {
            unsold.descendants(matching: .cell).matching(
                NSPredicate(format: "label BEGINSWITH 'Holding EXTM'")
            ).count >= 3
        }
        views.radioButtons["Losses Only"].firstMatch.click()
        wait("no holding without a loss") { !row("Holding EXCO", in: unsold).exists }
        views.radioButtons["By Holding"].firstMatch.click()
        wait("the holdings") { row("Holding EXCO", in: unsold).exists }
    }

    func testTheSalesAreExported() throws {
        openTax()
        XCTAssertTrue(sold.waitForExistence(timeout: 20))
        // The server's file of the year, and not one that is made of the rows, as in other views.
        app.typeKey("e", modifierFlags: [.command, .shift])
        let folder = try file("lots").deletingLastPathComponent()
        chooseInPanel(folder.path, button: "Save")
        // It is read from the server and written once the panel has gone.
        var saved: URL?
        wait("the file") {
            saved = try? FileManager.default
                .contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .first { $0.lastPathComponent.hasPrefix("purser-sales-2026") }
            return saved != nil
        }
        let text = try String(contentsOf: XCTUnwrap(saved), encoding: .utf8)
        XCTAssertTrue(text.contains("EXTM"), String(text.prefix(200)))
    }

    // MARK: What if I sell

    func testASaleIsEstimatedByMethod() {
        openTax()
        choose("Account", "Holdings", "What If I Sell…")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        let holding = sheet.comboBoxes["sell.holding"].firstMatch
        XCTAssertTrue(holding.waitForExistence(timeout: 5))
        holding.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("EXTM\t")
        XCTAssertTrue(estimate.waitForExistence(timeout: 10))
        type("25")
        wait("the oldest first") { estimated("+$2,147.00") }
        XCTAssertEqual(sheet.tables["tax.estimate"].firstMatch.label, "Lots It Uses")
        pick("Last Bought", in: "sell.way")
        wait("another gain") { !estimated("+$2,147.00") }
        // Return ends the typing and closes nothing; Escape is Done.
        app.typeKey(.return, modifierFlags: [])
        pause(0.5)
        XCTAssertTrue(sheet.exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    }

    func testASaleIsEstimatedFromChosenLots() {
        openTax()
        let holding = row("Holding EXTM", in: unsold)
        scrollPage(to: holding)
        holding.click()
        choose("Account", "Holdings", "What If I Sell…")
        XCTAssertTrue(estimate.waitForExistence(timeout: 10))
        pick("Choose Lots", in: "sell.way")
        type("10")
        let newest = sheet.textFields["Shares from Dec 6, 2026, 10 left"].firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 10))
        newest.click()
        app.typeText("10")
        wait("the loss of that lot") { estimated("-$64.50") }
        sheet.buttons["sell.done"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    }

    /// A holding without lots cannot be estimated until its lots are imported.
    func testLotsAreImportedFromTheEstimate() {
        openTax()
        choose("Account", "Holdings", "What If I Sell…")
        let holding = sheet.comboBoxes["sell.holding"].firstMatch
        XCTAssertTrue(holding.waitForExistence(timeout: 5))
        XCTAssertTrue(estimate.waitForExistence(timeout: 10))
        let importLots = sheet.buttons["sell.importLots"].firstMatch
        XCTAssertFalse(importLots.exists)
        holding.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("EXBD\t")
        XCTAssertTrue(importLots.waitForExistence(timeout: 5))
        importLots.click()
        wait("the import, over the estimate") { app.sheets.count == 2 }
        app.typeKey(.escape, modifierFlags: [])
        wait("back at the estimate") { app.sheets.count == 1 }
        XCTAssertTrue(importLots.exists)
        sheet.buttons["sell.done"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    }

    private func type(_ shares: String) {
        sheet.textFields["sell.shares"].firstMatch.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText(shares)
    }

    // MARK: Without the pointer

    func testTheTaxViewFromTheKeyboard() {
        openTax()
        // The other view and back.
        app.typeKey("[", modifierFlags: [.command, .shift])
        wait("another view") { !unsold.exists }
        app.typeKey("]", modifierFlags: [.command, .shift])
        XCTAssertTrue(unsold.waitForExistence(timeout: 20))
        wait("the holdings") { row("Holding EXTM", in: unsold).exists }

        tab(to: unsold)
        app.typeText("EXTM")
        app.typeKey(.rightArrow, modifierFlags: [])
        wait("its lots") { row("Holding Jul 9, 2024", in: unsold).exists }
        app.typeKey(.leftArrow, modifierFlags: [])
        wait("folded") { !row("Holding Jul 9, 2024", in: unsold).exists }

        // The estimate, of the selected holding.
        choose("Account", "Holdings", "What If I Sell…")
        XCTAssertTrue(estimate.waitForExistence(timeout: 10))
        tab(to: sheet.textFields["sell.shares"].firstMatch)
        app.typeKey("a", modifierFlags: .command)
        app.typeText("25")
        wait("the answer") { estimated("+$2,147.00") }
        tab(to: sheet.popUpButtons["sell.way"].firstMatch)
        app.typeKey(" ", modifierFlags: [])
        app.typeText("Choose")
        app.typeKey(.return, modifierFlags: [])
        // Around the sheet to the shares, and on to the lot.
        tab(to: sheet.textFields["sell.shares"].firstMatch)
        app.typeKey("a", modifierFlags: .command)
        app.typeText("10")
        tab(to: sheet.textFields["Shares from Dec 6, 2026, 10 left"].firstMatch)
        app.typeText("10")
        wait("the loss") { estimated("-$64.50") }
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    }
}
