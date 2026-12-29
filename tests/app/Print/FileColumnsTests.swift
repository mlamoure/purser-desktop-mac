import AppKit
import Testing

@testable import PurserKit

/// What a file says in columns of its own, because it has no symbols, no bold and no second line.
@MainActor @Suite(.serialized) struct FileColumnsTests {
    /// The cells of a column, by its heading.
    private func column(_ title: String, of rows: [[String]]) throws -> [String] {
        let place = try #require(rows.first?.firstIndex(of: title), "\(title)")
        return rows.dropFirst().map { $0[place] }
    }

    private func file(_ table: ReportTable) throws -> [[String]] {
        PrintHarness.rows(try ReportFile.csv(table, showsMemos: false))
    }

    /// The rows on the lines of a table as its outline stands.
    private func shown<Row>(_ table: TableController<Row>) -> [Row] {
        (0..<table.table.numberOfRows).compactMap { table.row(atTableRow: $0) }
    }

    // MARK: Currency

    /// Two amounts of two currencies are not of one because a file has no sign for them.
    @Test func eachHoldingNamesItsCurrency() async throws {
        let household = SyntheticBackend(rows: 60, scene: .investments)
        let whole = try #require(household.handler(of: "/holdings/portfolio"))
        household.answer("/holdings/portfolio") { request in
            let answer = try whole(request).decode(JSONValue.self)
            func changed(_ list: String, _ isPlan: (JSONValue) -> Bool) -> JSONValue {
                .array(
                    (answer[list]?.elements ?? []).map {
                        isPlan($0) ? $0.with(["currency": "EUR"]) : $0
                    })
            }
            let plan = JSONValue.string("f5298bac-ca6f-57fd-9a0f-419bfaf720c4")
            return try .synthetic(
                answer.with(["accounts": changed("accounts") { $0["account_id"] == plan }]))
        }
        let home = try await PrintHarness(backend: household)
        let page = try await home.open(.investments, as: InvestmentsPage.self)
        let view = try #require(page.current as? HoldingsController)
        await home.wait("the rows") { view.table.table.numberOfRows > 2 }
        #expect(view.model.choices.grouping == .account)
        let rows = try await home.export()
        let currencies = try column("Currency", of: rows)
        #expect(Set(currencies).isSuperset(of: ["USD", "EUR"]))
        // The same in the file of dragged rows, though these are all of one currency.
        let euros = try #require(shown(view.table).first { $0.currency == "EUR" })
        let dragged = try file(view.lines([euros]))
        #expect(try column("Currency", of: dragged) == ["EUR"])
        #expect(dragged[0] == rows[0])
    }

    @Test func aCurrencyThatIsNotKnownIsNotNamed() throws {
        let table = ReportTable(
            columns: [ReportColumn(id: "amount", title: "Amount", kind: .figure)],
            lines: ["USD", Values.unknownCurrency, nil].map {
                ReportLine(cells: [ReportCell(text: "1")], currency: $0)
            })
        #expect(
            try file(table) == [["Amount", "Currency"], ["1", "USD"], ["1", ""], ["1", ""]])
    }

    /// Every file with an amount says what it is in, also where all are the same.
    @Test func everyPageNamesTheCurrency() async throws {
        let home = try await PrintHarness(rows: 60, scene: .investments)
        for route in [Route.accounts, .bills, .spending, .budgets, .investments] {
            home.window.go(route)
            await home.wait("\(route)") { home.window.canPerform(.printPage) }
            #expect(try await column("Currency", of: home.export()).contains("USD"), "\(route)")
        }
        for view in ["performance", "allocation"] {
            home.window.showView(view)
            await home.wait("\(view)") {
                (home.window.page as? any Reporting)?.report?.name.lowercased().hasSuffix(view)
                    == true
            }
            for table in 0..<((home.window.page as? any Reporting)?.report?.tables.count ?? 0) {
                home.chosenTable = table
                let currencies = try await column("Currency", of: home.export())
                #expect(Set(currencies) == ["USD"], "\(view) \(table)")
            }
        }
    }

    // MARK: Totals among the rows

    @Test func theTotalsOfAccountsAreNoAccounts() async throws {
        let home = try await PrintHarness(rows: 60)
        let page = try await home.open(.accounts, as: AccountsPage.self)
        let rows = try await home.export()
        let kinds = try column("Row", of: rows)
        #expect(Set(kinds) == ["group", "account"])
        #expect(kinds == shown(page.table).map { $0.isHeading ? "group" : "account" })
        #expect(rows[0].last == "Row", "after what the table shows")
    }

    /// An open category has the amounts of the lines under it: with them it would count twice.
    @Test func whatSpendingAddsUpIsMarked() async throws {
        let home = try await PrintHarness(rows: 60)
        let page = try await home.open(.spending, as: SpendingPage.self)
        await home.wait("the rows") { page.table.table.numberOfRows > 2 }
        let closed = try await column("Row", of: home.export())
        #expect(Set(closed) == ["category", "total"] && closed.count { $0 == "total" } == 1)
        let outline = try #require(page.table.outline)
        let place = try #require(
            (0..<outline.numberOfRows).first { outline.isExpandable(outline.item(atRow: $0)!) })
        outline.expandItem(outline.item(atRow: place))
        await home.wait("what is under it") { outline.numberOfRows > closed.count }
        await home.wait("it is read") {
            shown(page.table).allSatisfy { $0.kind != .note }
        }
        let rows = try await home.export()
        let (kinds, amounts) = (try column("Row", of: rows), try column("Amount", of: rows))
        #expect(kinds.count { $0 == "subtotal" } == 1 && kinds[place] == "subtotal")
        // Without the marked lines the rest is the total.
        func sum(_ kind: (String) -> Bool) -> Decimal {
            zip(kinds, amounts).reduce(0) {
                $0 + (kind($1.0) ? Decimal(string: $1.1) ?? 0 : 0)
            }
        }
        #expect(sum { $0 == "category" } == sum { $0 == "total" })
    }

    @Test func whatHoldingsAreIsNamed() async throws {
        let home = try await PrintHarness(rows: 60, scene: .investments)
        let page = try await home.open(.investments, as: InvestmentsPage.self)
        let view = try #require(page.current as? HoldingsController)
        await home.wait("the rows") { view.table.table.numberOfRows > 2 }
        let kinds = try await column("Row", of: home.export())
        #expect(Set(kinds).isSuperset(of: ["account", "holding", "total"]))
        #expect(!kinds.contains(""))
    }

    // MARK: Voided

    /// Whether it was posted before or never was: no amount to add up, and why.
    @Test func aVoidedRowHasNoAmount() async throws {
        let values = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)
        func row(_ id: String, _ changes: [String: JSONValue]) throws -> RegisterTransaction {
            let row: JSONValue = [
                "id": .string(id), "date": "2026-12-10", "payee": "Contoso Coffee",
                "description": nil, "memo": nil, "status": "posted", "origin": "import",
                "amount": "-4.5000", "balance": "1200.0000", "account_path": "assets.checking",
                "category_path": "expenses.dining", "transfer_account_path": nil,
                "is_transfer": false, "needs_review": false, "clearing_status": "cleared",
                "clearing_date": "2026-12-11", "created_at": "2026-12-10T10:00:00Z",
            ]
            return try Coding.decoder.decode(
                RegisterTransaction.self, from: Coding.encoder.encode(row.with(changes)))
        }
        let rows = try [
            row("plain", [:]),
            row("posted", ["amount": "0", "void": ["amount": "-4.5000", "note": "Twice"]]),
            row("pending", ["status": "void", "amount": "-7.2500"]),
        ]
        let context = RegisterContext(
            accountPath: "assets.checking", currency: "USD", hasFeed: true,
            names: PathNames([(path: "expenses.dining", name: "Dining")]),
            values: values, today: LedgerDay("2026-12-13"))
        let report = RegisterReport(
            columns: [
                ReportColumn(id: "payee", title: "Payee"),
                ReportColumn(id: "amount", title: "Amount", kind: .figure),
            ], places: [:], usual: .init(context: context), open: [], picked: .rows([]))
        let table = try await report.table(rows, totals: nil, selected: nil)
        #expect(
            try file(table) == [
                ["Payee", "Amount", "Voided", "Currency"],
                ["Contoso Coffee", "-4.5000", "", "USD"], ["Contoso Coffee", "", "yes", "USD"],
                ["Contoso Coffee", "", "yes", "USD"],
            ])
        // The page and paper still show what it was.
        #expect(table.lines.map { $0.cells[1].text } == ["-$4.50", "-$4.50", "-$7.25"])

        // Copy has the columns of the page only.
        let amount = try #require(
            RegisterColumns.make(
                showsBalances: { true }, showsMemos: { false }, chip: { _ in nil }, onMark: { _ in }
            ).first { $0.id == "amount" })
        let copied = rows.map {
            amount.cell(RegisterItem($0, canWrite: true, in: context)).copied
        }
        #expect(copied == ["-4.5000", "", ""])
    }

    // MARK: What a second line says

    @Test func aRateSaysWhatItIsMeasuredOver() async throws {
        let home = try await PrintHarness(rows: 60, scene: .investments)
        let page = try await home.open(.investments, as: InvestmentsPage.self)
        home.window.showView("performance")
        let view = try #require(page.current as? PerformanceController)
        await home.wait("the period") { view.report != nil && !view.model.breakdown.isEmpty }
        home.chosenTable = 1
        let rows = try await home.export()
        let rates = try column("Your return", of: rows)
        let periods = try column("Your return, period", of: rows)
        #expect(rates.contains { !$0.isEmpty })
        for (rate, period) in zip(rates, periods) {
            #expect(
                rate.isEmpty == period.isEmpty && ["", "a year", "whole period"].contains(period))
        }

        let holding = try await home.open(
            .holding(account: InvestmentsHarness.plan, symbol: "EXTM"), as: HoldingPage.self)
        await home.wait("the lots") { !holding.model.lotRows.isEmpty }
        home.chosenTable = 0
        let lots = try await home.export()
        #expect(try column("Total return, period", of: lots).contains { !$0.isEmpty })
        #expect(try Set(column("Row", of: lots)).isSuperset(of: ["lot"]))
    }

    /// Two lots of one holding are two lines with the same name.
    @Test func aLotHasItsDayAndItsShares() async throws {
        let home = try await PrintHarness(rows: 60, scene: .investmentsTax)
        let page = try await home.open(.investments, as: InvestmentsPage.self)
        home.window.showView("tax")
        let view = try #require(page.current as? TaxController)
        await home.wait("the year") { view.report != nil }
        view.model.view = .lot
        await home.wait("the lots") {
            view.report != nil && view.lists.unsold.given.contains { $0.lot != nil }
        }
        let rows = view.lists.unsold.given
        let written = try file(view.lists.lines(rows, of: view.lists.unsold))
        let (kinds, days) = (try column("Row", of: written), try column("Bought", of: written))
        let shares = try column("Shares", of: written)
        #expect(kinds.contains("lot"))
        for (place, kind) in kinds.enumerated() where kind == "lot" {
            #expect(LedgerDay(days[place]) != nil && Money(shares[place])?.isPositive == true)
        }
        #expect(try Set(column("Currency", of: written)) == ["USD"])
    }

    @Test func thePayoffComparisonHasItsWarnings() throws {
        let household = SyntheticBackend(rows: 20, scene: .loans)
        let account = "0eb832c3-d5aa-47e5-a632-92997cc5ee8f"
        let read = try #require(
            household.handler(of: "/accounts/{id}/payoff")
                ?? household.handler(of: "/accounts/\(account)/payoff"))
        let answer = try read(.get("/accounts/\(account)/payoff")).decode(JSONValue.self)
        let ways = (answer["comparison"]?.elements ?? []).map { $0.with(["balance_grows": true]) }
        for (changed, grows) in [(answer, ""), (answer.with(["comparison": .array(ways)]), "yes")] {
            let payoff = try Coding.decoder.decode(
                LoanPayoff.self, from: Coding.encoder.encode(changed))
            let values = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)
            let rows = try file(payoff.comparisonTable(values))
            #expect(try column("Balloon", of: rows).first == "19397.0800")
            #expect(try column("Balloon due", of: rows).first == "2032-02-01")
            #expect(try column("Balance grows", of: rows).allSatisfy { $0 == grows })
            #expect(!rows.joined().contains { $0.contains("$") && $0.contains("Balloon") })
        }
    }

    // MARK: Read to the end

    /// Between two pages the totals are there and the rest of the rows is not.
    @Test(arguments: ["/investments/tax/unsold", "/investments/tax/sales"])
    func theTaxViewIsPrintedOnceEveryPageIsRead(_ path: String) async throws {
        let household = SyntheticBackend(rows: 60, scene: .investmentsTax)
        let whole = try #require(household.handler(of: path))
        let isReady = DispatchSemaphore(value: 0)
        household.answer(path) { request in
            let isSecond = request.query.contains { $0.name == "cursor" }
            if isSecond { _ = isReady.wait(timeout: .now() + 20) }
            let rest = request.query.filter { $0.name != "cursor" }.map {
                ($0.name, $0.value ?? "")
            }
            let answer = try whole(.get(path, query: rest)).decode(JSONValue.self)
            return try .synthetic(isSecond ? answer : answer.with(["next_cursor": "2"]))
        }
        let home = try await PrintHarness(backend: household)
        home.window.go(.investments)
        let page = try #require(home.window.page as? InvestmentsPage)
        await home.wait("its views") { page.views.contains { $0.id == "tax" } }
        home.window.showView("tax")
        let view = try #require(page.current as? TaxController)
        await home.wait("the first page") {
            !view.lists.unsold.given.isEmpty && !view.lists.sold.given.isEmpty
                && view.lists.sold.given == view.model.soldRows
                && view.lists.unsold.given == view.model.unsoldRows
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(view.report == nil && !view.model.listsAreComplete)
        isReady.signal()
        await home.wait("every page") { view.report != nil }
        #expect(view.model.listsAreComplete)
    }

    /// The next group's summary is here before its lists: rows that are copied then are still the
    /// ones before, in the currency they are shown in.
    @Test func eachTaxTableNamesTheCurrencyOfItsOwnRows() async throws {
        let (euros, dollars) = (
            "285376b8-fb4e-53ed-8bb5-9dab6baf6652", "19e8165c-eaee-43a2-b269-8cd340abe90a"
        )
        let household = SyntheticBackend(rows: 60, scene: .investmentsTax)
        let accounts = try #require(household.handler(of: "/accounts"))
        household.answer("/accounts") { request in
            try .synthetic(
                .array(
                    accounts(request).decode(JSONValue.self).elements.map {
                        $0["id"]?.stringValue == euros
                            ? $0.with(["currency": .string("EUR")]) : $0
                    }))
        }
        for path in ["/investments/tax", "/investments/tax/sales", "/investments/tax/unsold"] {
            let usual = try #require(household.handler(of: path))
            household.answer(path) { request in
                let isNext = request.query.contains { $0.name == "group" }
                if isNext, path != "/investments/tax" {
                    throw SyntheticRefusal.unanswered(request)
                }
                let answer = try usual(request).decode(JSONValue.self)
                let own = (answer["accounts"]?.elements ?? []).filter {
                    $0["account_id"]?.stringValue == (isNext ? dollars : euros)
                }
                return try .synthetic(answer.with(["accounts": .array(own)]))
            }
        }
        let home = try await PrintHarness(backend: household)
        home.window.go(.investments)
        let page = try #require(home.window.page as? InvestmentsPage)
        await home.wait("its views") { page.views.contains { $0.id == "tax" } }
        home.window.showView("tax")
        let view = try #require(page.current as? TaxController)
        await home.wait("the euros") { view.model.listsAreComplete && view.report != nil }
        page.choices.group = "brokerage"
        await home.wait("the next summary") { view.model.currency == "USD" }
        let lists = view.lists
        for (table, currency) in [
            (lists.turning, "USD"), (lists.unsold, "EUR"), (lists.sold, "EUR"),
        ] {
            let named = try column("Currency", of: file(lists.lines(of: table)))
            #expect(!named.isEmpty && Set(named).isSubset(of: [currency, ""]), "\(currency)")
            #expect(named.contains(currency), "\(table.exportName)")
        }
        #expect(view.report == nil)
    }
}
