import AppKit
import PDFKit
import Testing

@testable import PurserKit

/// Every other page with a table, on both papers and in a file. With `PURSER_REPORTS` set to a
/// folder, the PDFs stay there to be looked at.
@MainActor @Suite(.serialized) struct PagesPrintTests {
    private func home(_ scene: SyntheticScene? = nil) async throws -> PrintHarness {
        try await PrintHarness(rows: 120, scene: scene)
    }

    /// Prints on Letter and A4. What is on the first page, and the columns on every page.
    private func check(
        _ home: PrintHarness, _ name: String, has words: [String], columns: [String]
    ) async throws {
        for paper in PrintHarness.Paper.allCases {
            let pdf = try await home.print(paper)
            keep(pdf, "\(name) \(paper.rawValue)")
            let all = Self.plain(pdf.allWords)
            for words in words + columns {
                #expect(all.contains(Self.plain(words)), "\(words) in \(name) on \(paper)")
            }
            #expect(all.contains("Page 1 of \(pdf.pageCount)"))
        }
    }

    /// Words that were broken into lines are still the words.
    private static func plain(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func keep(_ pdf: PDFDocument, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PURSER_REPORTS"] else { return }
        pdf.write(to: URL(filePath: folder).appending(path: "\(name).pdf"))
    }

    private func titles(_ table: TableController<RegisterItem>) -> [String] {
        table.registerColumns().map(\.heading).filter { !$0.isEmpty }
    }

    private func titles<Row>(_ table: TableController<Row>) -> [String] {
        table.reportColumns.map(\.heading).filter { !$0.isEmpty }
    }

    /// Every figure of a table's visible rows, as the screen has it.
    private func figures<Row>(_ table: TableController<Row>) -> [String] {
        table.reportTable().lines.flatMap(\.cells).map(\.text).filter { $0.contains("$") }
    }

    /// Shows a view of an account's register, whether or not it has rows.
    private func show(_ view: RegisterView, of page: AccountPage, in home: PrintHarness) async {
        home.window.showView(view.rawValue)
        await home.wait("\(view.title)") {
            page.model?.filters.view == view && page.model?.total != nil
        }
    }

    @Test func anAccountsViews() async throws {
        let home = try await home()
        let page = try await home.open(
            .account(try home.account("Everyday Checking"), transaction: nil),
            as: AccountPage.self)
        for view in [RegisterView.all, .upcoming] {
            await show(view, of: page, in: home)
            #expect(home.window.canPerform(.printPage))
            try await check(
                home, "Account - \(view.title)", has: ["Everyday Checking", view.title],
                columns: titles(page.table).filter { $0 != "Balance" })
        }
        // Nothing waits for the bank there, so there is nothing to print.
        await show(.notCleared, of: page, in: home)
        #expect(page.model?.total == 0 && !home.window.canPerform(.printPage))
    }

    /// An account that a bank feeds: its marks are on paper by their shapes.
    @Test func whatHasNotCleared() async throws {
        let home = try await home()
        let fed = try #require(home.session.accounts.first { $0.connection != nil })
        let page = try await home.open(
            .account(fed.id, transaction: nil), as: AccountPage.self)
        await show(.notCleared, of: page, in: home)
        try #require(home.window.canPerform(.printPage))
        try await check(
            home, "Account - Not Cleared", has: [fed.name, "Not Cleared"],
            columns: titles(page.table).filter { $0 != "Balance" })
        let rows = try await home.export()
        #expect(rows.count == (page.model?.total ?? 0) + 1)
        #expect(rows.dropFirst().allSatisfy { !$0[0].isEmpty && $0[0] != "cleared" })
    }

    /// A brokerage account shows its holdings before its register, and prints what it shows.
    @Test func anAccountsHoldings() async throws {
        let home = try await home(.investments)
        let page = try await home.open(
            .account(InvestmentsHarness.plan, transaction: nil), as: AccountPage.self)
        let holdings = try #require(page.shownOwnView as? HoldingsController)
        try await check(
            home, "Account - Holdings", has: ["Retirement Plan"] + figures(holdings.table),
            columns: titles(holdings.table))
        #expect(home.window.canPerform(.exportFile))
    }

    @Test func theRowsThatALinkNames() async throws {
        let home = try await home()
        let all = try await home.open(
            .transactions(matching: TransactionFilters()), as: TransactionsPage.self)
        let ids = [4, 1].compactMap { all.table.rows[$0]?.id }
        try await home.open(
            .selection(TransactionSelection(ids: ids, note: "Two to look at")),
            as: SelectionPage.self)
        try await check(
            home, "Selected transactions",
            has: ["Selected transactions", "Two to look at", "Total of 2 transactions"],
            columns: ["Payee", "Account"])
        let rows = try await home.export()
        #expect(rows.count == 3)
    }

    @Test func transactionsAndSearchResults() async throws {
        let home = try await home()
        let page = try await home.open(
            .transactions(matching: TransactionFilters()), as: TransactionsPage.self)
        try await check(
            home, "Transactions", has: ["Transactions", "Everyday Checking"],
            columns: titles(page.table))
        let total = try #require(page.model?.total)
        let rows = try await home.export()
        #expect(rows.count == total + 1)
        #expect(rows[0].contains("Account") && !rows[0].contains("Agent"))
        page.search("coffee")
        await home.wait("what was searched for") {
            page.model?.total != nil && page.model?.total != total
        }
        if home.window.canPerform(.printPage) {
            try await check(home, "Search", has: ["Search: “coffee”"], columns: ["Payee"])
        }
    }

    @Test func accounts() async throws {
        let home = try await home()
        let page = try await home.open(.accounts, as: AccountsPage.self)
        try await check(
            home, "Accounts", has: ["Accounts", "Everyday Checking"] + figures(page.table),
            columns: titles(page.table))
        let rows = try await home.export()
        let checking = try #require(rows.first { $0[0] == "Everyday Checking" })
        let known = try #require(home.session.accounts.first { $0.name == "Everyday Checking" })
        #expect(checking.contains(try #require(known.balance?.string)))
        #expect(!rows.dropFirst().joined().contains { $0.contains("$") }, "no currency signs")
    }

    @Test func billsAndIncome() async throws {
        let home = try await home()
        let page = try await home.open(.bills, as: BillsPage.self)
        await home.wait("the rows") { page.table.table.numberOfRows > 2 }
        try await check(
            home, "Bills and income", has: ["Bills & income"] + figures(page.table),
            columns: titles(page.table))
        let rows = try await home.export()
        #expect(rows.count > 2)
    }

    @Test func spending() async throws {
        let home = try await home()
        let page = try await home.open(.spending, as: SpendingPage.self)
        await home.wait("the rows") { page.table.table.numberOfRows > 2 }
        try await check(
            home, "Spending by category",
            has: ["Spending"] + page.model.tiles.map(\.value) + figures(page.table),
            columns: titles(page.table))
        let rows = try await home.export()
        #expect(!rows.dropFirst().joined().contains { $0.contains("$") }, "no currency signs")
        home.window.showView(SpendingView.payees.rawValue)
        await home.wait("the payees") {
            page.model.query.view == .payees && home.window.canPerform(.printPage)
        }
        try await check(home, "Spending by payee", has: ["Payee"], columns: titles(page.table))
    }

    @Test func budgets() async throws {
        let home = try await home()
        let page = try await home.open(.budgets, as: BudgetsPage.self)
        await home.wait("the lines") { page.table.table.numberOfRows > 2 }
        try await check(
            home, "Budgets", has: ["Budgets", "Spent"] + figures(page.table),
            columns: titles(page.table))
        let rows = try await home.export()
        #expect(!rows.dropFirst().joined().contains { $0.contains("$") }, "no currency signs")
    }

    @Test func holdings() async throws {
        let home = try await home(.investments)
        let page = try await home.open(.investments, as: InvestmentsPage.self)
        let view = try #require(page.current as? HoldingsController)
        await home.wait("the rows") { view.table.table.numberOfRows > 2 }
        try await check(
            home, "Holdings", has: view.model.tiles.map(\.value) + figures(view.table),
            columns: titles(view.table))
        let rows = try await home.export()
        #expect(rows.count > 2)
    }

    @Test func performance() async throws {
        let home = try await home(.investments)
        let page = try await home.open(.investments, as: InvestmentsPage.self)
        home.window.showView("performance")
        let view = try #require(page.current as? PerformanceController)
        await home.wait("the period") { view.report != nil && !view.model.breakdown.isEmpty }
        try await check(
            home, "Performance",
            has: ["Investments", try #require(view.model.days)]
                + view.model.figures.map(\.tile.value) + figures(view.steps.table)
                + figures(view.breakdown.table),
            columns: titles(view.steps.table) + titles(view.breakdown.table))
        // The bars are of the screen only.
        #expect(view.steps.table.reportColumns.map(\.id) == ["name", "amount"])
        #expect(view.report?.tables.count == 2)
        let steps = try await home.export()
        #expect(steps.map(\.count) == Array(repeating: 4, count: view.model.steps.count + 1))
        home.chosenTable = 1
        let work = try await home.export()
        #expect(work.count == view.model.breakdown.count + 1)
        #expect(work[0].contains(view.model.versusTitle))
        #expect(!(steps + work.dropFirst()).joined().contains { $0.contains("$") })
    }

    @Test func allocation() async throws {
        let home = try await home(.investments)
        let page = try await home.open(.investments, as: InvestmentsPage.self)
        home.window.showView("allocation")
        let view = try #require(page.current as? AllocationController)
        await home.wait("the mix") { view.report != nil }
        view.mix.table.outline?.expandItem(nil, expandChildren: true)
        let opened = view.mix.table.table.numberOfRows
        #expect(opened > view.model.rows.count)
        try await check(
            home, "Allocation",
            has: ["Investments"] + figures(view.mix.table) + figures(view.location.table),
            columns: titles(view.mix.table) + titles(view.location.table))
        #expect(try await home.export().count == opened + 1, "the open classes with their holdings")
        home.chosenTable = 1
        let places = try await home.export()
        #expect(places.count == view.model.locationRows(view.model.location).count + 1)
    }

    /// The three tables on paper. In a file, the server's own sales and not what the page lists.
    @Test func tax() async throws {
        let household = SyntheticBackend(rows: 120, scene: .investmentsTax)
        // The server's file takes its time.
        let isReady = DispatchSemaphore(value: 0)
        household.answer("/investments/tax/sales.csv") { _ in
            _ = isReady.wait(timeout: .now() + 20)
            return .synthetic(Data("the server's own".utf8))
        }
        let home = try await PrintHarness(backend: household)
        let page = try await home.open(.investments, as: InvestmentsPage.self)
        home.window.showView("tax")
        let view = try #require(page.current as? TaxController)
        await home.wait("the year") { view.report != nil }
        try await check(
            home, "Tax",
            has: ["Investments", TaxModel.noTax] + view.model.figures.map(\.tile.value)
                + view.lists.all.flatMap(figures),
            columns: view.lists.all.flatMap(titles))
        #expect(home.window.canPerform(.exportFile) && page.canPerform(.exportFile))
        // While the server's file is on its way, Export… does not write one of the tables instead.
        let file = Task { try await view.model.export() }
        await home.wait("it is on its way") { view.model.isExporting }
        #expect(!home.window.canPerform(.exportFile) && home.window.canPerform(.printPage))
        home.window.perform(.exportFile)
        isReady.signal()
        #expect(try await file.value == Data("the server's own".utf8) && home.offered.isEmpty)
    }

    /// An account's own page prints the view of it that is in front, under the account's name.
    @Test func anAccountsOwnInvestments() async throws {
        let home = try await home(.investmentsTax)
        InvestmentChoices(preferences: home.session.preferences).period = .threeMonths
        let account = try #require(
            home.session.accounts.first { $0.id == "19e8165c-eaee-43a2-b269-8cd340abe90a" })
        let page = try await home.open(.account(account.id, transaction: nil), as: AccountPage.self)
        await home.wait("its views") { page.views.contains { $0.id == "tax" } }
        for view in ["performance", "allocation", "tax"] {
            home.window.showView(view)
            await home.wait("\(view)", within: .seconds(10)) {
                page.report?.name.hasPrefix("\(account.name) \(view.capitalized)") == true
            }
            let pdf = try await home.print()
            #expect(Self.plain(pdf.words(0)).contains(account.name))
        }
    }

    @Test func aHoldingAndItsLots() async throws {
        let home = try await home(.investments)
        let page = try await home.open(
            .holding(account: InvestmentsHarness.plan, symbol: "EXTM"), as: HoldingPage.self)
        await home.wait("the lots") { !page.model.lotRows.isEmpty }
        await home.wait("the benchmark's name") {
            page.lists.lots.reportColumns.contains { $0.title == "S&P 500 (SPY)" }
        }
        let lots = page.lists.lots.reportTable(rows: page.model.lotRows)
        try await check(
            home, "Holding",
            has: ["EXTM"] + page.model.tiles.map(\.value)
                + lots.lines.flatMap(\.cells).map(\.text).filter { $0.contains("$") },
            columns: lots.columns.map(\.title))
        let rows = try await home.export()
        #expect(rows.count == page.model.lotRows.count + 1)
    }

    /// A loan's register, then each way to pay it beside the others, then every day of the server's
    /// projection.
    @Test func aLoansPayoffSchedule() async throws {
        let home = try await home(.loans)
        let page = try await home.open(
            .account(home.account("Mortgage"), transaction: nil), as: AccountPage.self)
        let panel = try #require(page.panel?.reporting as? LoanPropertyPanel)
        await home.wait("the payoff") { panel.reportTables.count == 2 }
        let loan = try #require(panel.loan)
        let payoff = try #require(loan.payoff)
        let values = home.session.values
        let ways = payoff.rows(values)
        let (required, scheduled) = (payoff.curves.required.points, payoff.curves.scheduled.points)
        func money(_ money: Money) -> String { values.money(money, currency: payoff.currency) }
        try await check(
            home, "Loan",
            has: ["Transactions", LoanPayoff.comparisonTitle, LoanPayoff.pathTitle]
                + payoff.figures(values).map(\.value) + ways.flatMap { [$0.interest, $0.payoff] }
                + required.suffix(3).flatMap { [values.day($0.date), money($0.interest)] }
                + scheduled.suffix(3).flatMap { [values.day($0.date), money($0.interest)] },
            columns: ["From today", payoff.paidHeading, "Against required"]
                + ways.flatMap { [$0.label, "\($0.label), interest"] })

        // The file has the table that was chosen: here the last.
        home.chosenTable = 2
        let rows = try await home.export()
        let days = Set((required + scheduled).map(\.date.iso)).sorted()
        #expect(rows.dropFirst().map(\.first) == days)
        #expect(rows[0].count == 1 + 2 * ways.count + 1, "the date, the ways and the currency")
        let first = try #require(rows.dropFirst().first)
        #expect(first[1] == payoff.owed.string && first[2] == payoff.interestPaid.string)
        // Your schedule ends first, and its columns with it.
        let place = try #require(rows[0].firstIndex(of: ways[1].label))
        #expect(rows.count { !$0[place].isEmpty } == scheduled.count + 1)
        home.chosenTable = 1
        let compared = try await home.export()
        #expect(
            compared.dropFirst().map { $0[3] }
                == payoff.comparison.map { $0.interestToPay?.string ?? "" })
        home.chosenTable = 0
        #expect(try await home.export().count == page.model?.total.map { $0 + 1 })

        // A what-if is a way of its own, with its two payments apart in the file.
        loan.whatIf.extra = "200"
        loan.whatIf.onceAmount = "10000"
        loan.whatIf.onceOn = LedgerDay("2027-03-01")
        await home.wait("the what-if") { loan.payoff?.whatIf != nil }
        try await check(
            home, "Loan with a what-if",
            has: [try #require(loan.payoff?.scenarioSummary(values))],
            columns: ["One-time payment", "What-if, interest"])

        // Folded away on the page, the chart and its path are not on paper. The comparison is.
        page.perform(.toggleBalanceChart)
        let folded = try await home.print()
        #expect(!folded.allWords.contains(LoanPayoff.pathTitle))
        #expect(folded.allWords.contains(LoanPayoff.comparisonTitle))
        #expect(folded.pageCount < 8)
    }

    /// A property's register, under what it is and how much of it is owned.
    @Test func aPropertysEquity() async throws {
        let home = try await home(.loans)
        let page = try await home.open(
            .account(home.account("Home"), transaction: nil), as: AccountPage.self)
        let panel = try #require(page.panel?.reporting as? LoanPropertyPanel)
        await home.wait("the equity") { panel.property?.equity != nil }
        let model = try #require(panel.property)
        let values = home.session.values
        try await check(
            home, "Property",
            has: ["Home", "Equity"] + [model.equity?.equityWords(values)].compactMap(\.self)
                + (model.property?.facts(values) ?? []), columns: ["Date", "Amount"])
    }

    /// The commands are dimmed where there is nothing to print.
    @Test func thereIsNothingToPrintOnThePageThatHasNoTable() async throws {
        let home = try await home()
        home.window.go(.attention)
        for command in [CommandID.printPage, .pageSetup, .exportFile] {
            #expect(!home.window.canPerform(command))
        }
        try await home.open(.accounts, as: AccountsPage.self)
        for command in [CommandID.printPage, .pageSetup, .exportFile] {
            #expect(home.window.canPerform(command))
        }
    }
}
