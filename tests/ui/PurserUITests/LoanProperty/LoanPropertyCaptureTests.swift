import XCTest

/// The pages beside the web's, on the synthetic server, and their sheets.
@MainActor
final class LoanPropertyCaptureTests: AccountUITestCase {
    private func show(_ account: String, _ screen: String, sheet button: String? = nil) {
        launch(.signedIn, page: "account:\(account)")
        XCTAssertTrue(register.waitForExistence(timeout: 20))
        if let button {
            let button = app.windows.firstMatch.buttons[button].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 15))
            button.click()
            XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 10))
        }
        // The charts come after the first rows.
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 4))
        capture(screen)
    }

    func testLoan() { show("Mortgage", "loan") }
    func testTerms() { show("Mortgage", "loan-terms", sheet: "Loan Terms…") }
    func testProperty() { show("Home", "property") }
    func testValue() { show("Home", "property-value", sheet: "Record Value…") }
    func testDetails() { show("Home", "property-details", sheet: "Edit Details…") }
    func testDispose() { show("Home", "property-dispose", sheet: "Sell or Dispose…") }
}
