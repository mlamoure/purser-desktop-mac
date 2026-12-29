import XCTest

/// The pages beside the web's, on the synthetic server.
final class InvestmentsCaptureTests: InvestmentsUITestCase {
    private func open(_ page: String) {
        launch(.signedIn, page: page)
        // The figures and the charts come after the first rows.
        pause(4)
    }

    private func grouped(_ choice: String) {
        open("investments")
        let grouping = app.descendants(matching: .any)["holdings.grouping"].firstMatch
        if grouping.waitForExistence(timeout: 15) {
            grouping.radioButtons[choice].firstMatch.click()
        }
        pause(1)
        capture("investments-\(choice.lowercased().replacing(" ", with: "-"))")
    }

    func testInvestments() {
        open("investments")
        capture("investments")
    }
    func testByHolding() { grouped("Holding") }
    func testByTaxType() { grouped("Tax Type") }
    func testByAssetClass() { grouped("Asset Class") }

    func testPerformanceColumns() {
        open("investments")
        let columns = app.popUpButtons["holdings.columns"].firstMatch
        if columns.waitForExistence(timeout: 15) {
            columns.click()
            // The View menu has a view of the same name.
            columns.menuItems["Performance"].firstMatch.click()
        }
        pause(2)
        capture("investments-performance")
    }

    func testAccount() {
        open("account:Roth IRA")
        capture("investments-account")
    }

    func testHolding() {
        open("holding:Retirement Plan:EXTM")
        capture("holding")
    }

    func testAwards() {
        open("holding:Stock Plan:EXCO")
        let schedule = window.disclosureTriangles["holding.schedule"].firstMatch
        XCTAssertTrue(schedule.waitForExistence(timeout: 10))
        capture("holding-awards") {
            scroll(to: schedule)
            pause(1)
        }
    }

    /// Growth has nothing to compare with on the synthetic server, so it is seen here.
    func testLot() {
        openHolding("EXTM", in: Self.plan)
        pause(1)
        capture("holding-lot") {
            app.typeKey(.escape, modifierFlags: [])
            pause(1.5)
            let lot = row("Acquired Jul 9, 2024", in: lots)
            scroll(to: lot)
            lot.click()
            app.typeKey(" ", modifierFlags: [])
            pause(1)
        }
    }

    func testBuy() {
        openAccount(Self.ira)
        row("EXIN, ").click()
        choose("Account", "Holdings", "Record Buy…")
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        capture("holding-buy")
    }
}
