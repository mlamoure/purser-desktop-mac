import XCTest

/// Go To…, by keyboard, for each kind of place.
final class GoToTests: TransactionsUITestCase {
    private var field: XCUIElement { app.textFields["goTo.field"] }

    private func place(_ spoken: String) -> XCUIElement {
        app.tables["goTo.places"].descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@", spoken)
        ).firstMatch
    }

    private func find(_ typed: String, _ spoken: String) {
        app.typeKey("k", modifierFlags: .command)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.typeText(typed)
        XCTAssertTrue(place(spoken).waitForExistence(timeout: 10), spoken)
    }

    func testEachKindOpens() {
        launch(.signedIn, page: "overview")
        wait("the window") { isInFront("Overview") }
        find("everyday", "Everyday Checking, Account")
        app.typeKey(.return, modifierFlags: [])
        wait("the account") { isInFront("Everyday Checking") }
        XCTAssertFalse(field.exists)

        find("budg", "Budgets, Page")
        app.typeKey(.return, modifierFlags: [])
        wait("the page") { isInFront("Budgets") }

        find("contoso cof", "Contoso Coffee, Payee")
        app.typeKey(.return, modifierFlags: [])
        wait("Transactions, filtered") { isInFront("Transactions") }
        XCTAssertTrue(token("Payee: Contoso Coffee").waitForExistence(timeout: 10))

    }

    /// The suite's server holds nothing; the recorded household does.
    func testAHoldingOpens() {
        open()
        find("exco", "EXCO, ")
        app.typeKey(.return, modifierFlags: [])
        wait("the holding") { !isInFront("Transactions") }
    }

    func testNothingFoundOffersTheSearch() {
        open()
        find("cofee", "Search every account for “cofee”")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.buttons["Search for “coffee”"].waitForExistence(timeout: 10))
    }

    func testArrowsEscapeAndANewTab() {
        open()
        app.typeKey("k", modifierFlags: .command)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(isInFront("Transactions"))
        find("budg", "Budgets, Page")
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: .command)
        wait("a second tab") { app.windows.firstMatch.tabs.count == 2 }
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    }
}
