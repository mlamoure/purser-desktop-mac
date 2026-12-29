import XCTest

/// The check of the screens that no capture shows: the search's results and each kind of account.
final class OtherScreensTests: PurserUITestCase {
    private func check(_ page: String, as screen: String, scene: String? = nil) {
        launch(.synthetic, page: page, scene: scene, environment: ["PURSER_SYNTHETIC_ROWS": "60"])
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15), screen)
        // The charts and summaries come after the lists.
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 3))
        checkAccessibility(screen)
    }

    func testSearchResults() {
        check("transactions?q=coffee", as: "search")
    }

    func testMoneyAccounts() {
        continueAfterFailure = true
        for name in ["Joint Checking", "Savings", "Example Card"] {
            check("account:\(name)", as: "account-\(name)")
        }
    }

    func testLoanAndProperty() {
        continueAfterFailure = true
        for name in ["Mortgage", "Home"] { check("account:\(name)", as: "account-\(name)") }
    }

    func testBrokerage() {
        check("account:Index Brokerage", as: "account-Index Brokerage", scene: "investments")
    }
}
