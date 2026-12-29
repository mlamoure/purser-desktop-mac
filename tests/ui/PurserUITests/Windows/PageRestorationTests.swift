import XCTest

/// Every page after a quit: its view, filters, sort, columns, chart, selection and place.
final class PageRestorationTests: WindowsUITestCase {
    func testOverview() throws {
        try comesBack("overview") {
            app.windows.firstMatch.scrollViews["overview"].firstMatch
                .scroll(byDeltaX: 0, deltaY: -260)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        }
    }

    func testNeedsAttention() throws {
        try comesBack("attention") {
            choose("View", "Sort By", "Strongest First")
            app.typeKey("]", modifierFlags: [.command, .shift])
            selectRow(at: 0.7)
        }
    }

    func testTransactions() throws {
        try comesBack("transactions") {
            choose("View", "Show Voided")
            choose("View", "Sort By", "Payee")
            choose("View", "Columns", "Category")
            scrollList()
            selectRow()
        }
    }

    /// The search is not saved: it says what a person looked for. All else of its page is.
    func testSearchResults() throws {
        open("transactions")
        expect(front: "Transactions")
        choose("View", "Show Voided")
        choose("View", "Sort By", "Amount")
        let all = try settled()
        app.typeKey("f", modifierFlags: .command)
        let field = app.searchFields.firstMatch
        wait("the field is open") { field.exists && field.frame.width > 100 }
        app.typeText("market")
        wait("what was found") { ((try? picture()) ?? all) != all }
        _ = try settled()
        attach("before")
        quit()
        XCTAssertFalse(try savedState().localizedCaseInsensitiveContains("market\""))
        reopen()
        expect(front: "Transactions")
        XCTAssertNotEqual(field.exists ? field.value as? String : "", "market")
        try expect(all)
        attach("after")
    }

    func testTransactionsThatALinkNames() throws {
        try comesBack("selection:e736dbd8-8621-4f69-955d-d420ca80300a") {
            choose("View", "Columns", "Category")
            selectRow(at: 0.1)
        }
    }

    func testSpending() throws {
        try comesBack("spending") {
            choose("View", "Period", "Last Month")
            choose("View", "Sort By", "Category")
            selectRow(at: 0.3)
        }
    }

    func testBills() throws {
        try comesBack("bills") {
            scrollList(120)
            selectRow(at: 0.4)
        }
    }

    func testBudgets() throws {
        try comesBack("budgets") {
            app.typeKey("b", modifierFlags: [.command, .option])
            app.typeKey("]", modifierFlags: [.command, .shift])
            scrollList(100)
            selectRow(at: 0.4)
        }
    }

    func testAccounts() throws {
        try comesBack("accounts") {
            choose("View", "Show Closed Accounts")
            choose("View", "Columns", "Ledger Path")
            choose("View", "Sort By", "Balance")
            selectRow(at: 0.2)
        }
    }

    func testAHeadingAmongTheAccounts() throws {
        try comesBack("accounts") { selectRow(at: 0.07) }
    }

    // MARK: Investments

    func testInvestments() throws {
        try comesBack("investments", scene: "investments") {
            app.windows.firstMatch.radioButtons["Asset Class"].firstMatch.click()
            scrollList(150)
            selectRow(at: 0.4)
        }
    }

    func testHolding() throws {
        try comesBack("holding:Retirement Plan:EXTM", scene: "investments") {
            choose("Account", "Holdings", "Show Closed Lots")
            app.windows.firstMatch.scrollViews["holding"].firstMatch
                .scroll(byDeltaX: 0, deltaY: -300)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
            selectRow(at: 0.5)
        }
    }

    // MARK: Accounts

    /// A synthetic loan and property have no transactions, so no row to select.
    private func account(_ name: String, hasRows: Bool = true) throws {
        try comesBack("account:\(name)") {
            choose("View", "Show Voided")
            choose("View", "Columns", "Category")
            choose("View", "Sort By", "Payee")
            if hasRows { selectRow(at: 0.3) }
        }
    }

    /// The one with a long list: its place in it, too, with the balance chart put away.
    func testChecking() throws {
        try comesBack("account:Checking") {
            app.typeKey("b", modifierFlags: [.command, .option])
            choose("View", "Columns", "Category")
            scrollList()
            selectRow()
        }
    }

    func testTheViewOfAnAccount() throws {
        try comesBack("account:Checking") {
            app.typeKey("]", modifierFlags: [.command, .shift])
        }
    }

    func testSavings() throws { try account("Savings") }
    func testCreditCard() throws { try account("Example Card") }
    func testLoan() throws { try account("Mortgage", hasRows: false) }
    func testProperty() throws { try account("Home", hasRows: false) }

    func testBrokerage() throws {
        try comesBack("account:Roth IRA", scene: "investments") { selectRow(at: 0.3) }
    }
}
