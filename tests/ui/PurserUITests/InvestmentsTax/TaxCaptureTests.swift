import XCTest

/// The tax view and its sheets beside the web's. Their household is the recorded one, which the
/// server beside them gets from `record_investments_tax.py --household`.
final class TaxCaptureTests: TaxUITestCase {
    func testTax() {
        openTax()
        pause(1)
        capture("investments-tax")
    }

    func testTaxEnd() {
        openTax()
        pause(1)
        capture("investments-tax-sold") {
            scrollPage(to: text("Purser estimates no tax."))
            pause(1)
        }
    }

    private func openSell() {
        openTax()
        let holding = row("Holding EXTM", in: unsold)
        scrollPage(to: holding)
        holding.click()
        choose("Account", "Holdings", "What If I Sell…")
        XCTAssertTrue(estimate.waitForExistence(timeout: 10))
    }

    func testSell() {
        openSell()
        pause(1)
        capture("investments-sell")
    }

    func testSellLots() {
        openSell()
        pick("Choose Lots", in: "sell.way")
        sheet.textFields["sell.shares"].firstMatch.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("10")
        let newest = sheet.textFields["Shares from Dec 6, 2026, 10 left"].firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 10))
        newest.click()
        app.typeText("10")
        wait("the loss of that lot") { estimated("-$64.50") }
        capture("investments-sell-lots")
    }

    private func openImport(_ name: String) throws {
        openTax()
        let holding = row("Holding EXTM", in: unsold)
        scrollPage(to: holding)
        holding.click()
        choose("Account", "Holdings", "Import Lots…")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        try giveFile(name)
    }

    func testImport() throws {
        try openImport("lots")
        XCTAssertTrue(element("lots.plan").waitForExistence(timeout: 10))
        pause(1)
        capture("investments-lots")
    }

    func testImportColumns() throws {
        try openImport("columns")
        see("Choose the columns for")
        capture("investments-lots-columns")
    }

    func testColumnSet() {
        openInvestments()
        choose("View", "Columns", "New Column Set…")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        capture("investments-columns")
    }
}
