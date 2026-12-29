import XCTest

/// Accessibility Inspector finds nothing without a name on the tax view or in any of the sheets.
final class TaxNamesTests: TaxUITestCase {
    /// The system stops an audit after fifteen seconds, and reads the whole window in it. So the
    /// tables have few rows here, and the sheets are opened over an account's holdings.
    func testTheTaxView() throws {
        openTax()
        pickYear("2025")
        element("tax.view").radioButtons["Losses Only"].firstMatch.click()
        wait("fewer rows") { !row("Holding EXCO", in: unsold).exists }
        try auditNames(oneByOne: true)
    }

    private func openSheet(_ command: String) {
        launch(.synthetic, page: "account:\(Self.taxable)", scene: "investments-tax")
        XCTAssertTrue(outline.waitForExistence(timeout: 30))
        let holding = row("EXTM, ")
        wait("the holdings") { holding.exists }
        // The estimate is of the selected holding.
        holding.click()
        choose("Account", "Holdings", command)
    }

    func testWhatIfISell() throws {
        openSheet("What If I Sell…")
        XCTAssertTrue(estimate.waitForExistence(timeout: 10))
        pick("Choose Lots", in: "sell.way")
        XCTAssertTrue(element("sell.lots").waitForExistence(timeout: 10))
        try auditNames(oneByOne: true)
    }

    func testImportLots() throws {
        openSheet("Import Lots…")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        try giveFile("columns")
        see("Choose the columns for")
        try auditNames(oneByOne: true)
        try giveFile("lots")
        XCTAssertTrue(element("lots.plan").waitForExistence(timeout: 10))
        try auditNames(oneByOne: true)
    }

    func testANewColumnSet() throws {
        openInvestments()
        choose("View", "Columns", "New Column Set…")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        try auditNames(oneByOne: true)
    }
}
