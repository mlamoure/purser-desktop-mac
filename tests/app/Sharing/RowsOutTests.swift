import AppKit
import Testing

@testable import PurserKit

/// Rows dragged out of each page: the file is what Export… writes of the same rows.
@MainActor @Suite(.serialized) struct RowsOutTests {
    private func home(_ scene: SyntheticScene? = nil) async throws -> PrintHarness {
        try await PrintHarness(rows: 120, scene: scene)
    }

    /// Lets go of the drag that starts at the first selected row, and reads its file.
    private func drop<Row>(
        _ table: TableController<Row>, in home: PrintHarness
    ) async throws -> [[String]] {
        let lines = table.table.selectedRowIndexes
        let writers = lines.compactMap { table.dragWriter(forRow: $0) }
        let drags = writers.compactMap { $0 as? TableDrag }
        #expect(drags.count == 1, "one file for the whole selection")
        if table.selectedCount <= TableDragLabel.rows {
            #expect(writers.count == table.selectedCount, "the system counts the rows")
        }
        return try await file(of: try #require(drags.first), in: home)
    }

    private func file(of drag: TableDrag, in home: PrintHarness) async throws -> [[String]] {
        let url = home.folder.appending(path: "dropped \(UUID().uuidString).csv")
        let problem = await write(drag, to: url)
        #expect(problem == nil)
        return PrintHarness.rows(try String(contentsOf: url, encoding: .utf8))
    }

    private func write(_ drag: TableDrag, to url: URL) async -> String? {
        await withCheckedContinuation { done in
            drag.writer.filePromiseProvider(drag, writePromiseTo: url) {
                done.resume(returning: $0?.localizedDescription)
            }
        }
    }

    /// Selects some rows and compares their file with the same rows of the export.
    private func check<Row>(
        _ table: TableController<Row>, _ lines: IndexSet, in home: PrintHarness,
        exported: [[String]]? = nil
    ) async throws {
        table.table.selectRowIndexes(lines, byExtendingSelection: false)
        try #require(table.selectedCount > 1)
        let name = table.exportName
        let all = if let exported { exported } else { try await home.export() }
        let rows = try await drop(table, in: home)
        #expect(rows.first == all.first, "\(name)'s headings")
        #expect(rows.count == table.selectedCount + 1, "\(name)")
        for row in rows { #expect(all.contains(row), "\(name): \(row)") }
        // The same rows are what Share… takes, wherever the keyboard is.
        #expect(home.window.canPerform(.share), "\(name)")
        let request = try #require(home.window.sharedTable?.choices?.shareRequest)
        #expect(request.table === table.table && request.offer.name == name)
        #expect(
            PrintHarness.rows(
                try ReportFile.csv(
                    await request.offer.read { _ in }, showsMemos: request.offer.showsMemos))
                == rows)
    }

    @Test func anAccountsRegister() async throws {
        let home = try await home()
        #expect(!home.window.canPerform(.share), "nothing is selected")
        let page = try await home.open(
            .account(try home.account("Everyday Checking"), transaction: nil),
            as: AccountPage.self)
        #expect(!home.window.canPerform(.share))
        for memos in [false, true] {
            home.session.showsMemos = memos
            try await check(page.table, [1, 2, 5], in: home)
        }
    }

    @Test func transactionsAndSearchResults() async throws {
        let home = try await home()
        let page = try await home.open(
            .transactions(matching: TransactionFilters()), as: TransactionsPage.self)
        try await check(page.table, [0, 3, 4], in: home)
        let ids = [4, 1, 7].compactMap { page.table.rows[$0]?.id }
        let total = page.model?.total
        let counts = Dictionary(grouping: page.table.rows.loaded, by: \.words.name)
        page.search(try #require(counts.max { $0.value.count < $1.value.count }?.key))
        await home.wait("what was searched for") {
            page.model?.total != nil && page.model?.total != total
                && page.table.table.numberOfRows > 1
        }
        try await check(page.table, [0, 1], in: home)
        let named = try await home.open(
            .selection(TransactionSelection(ids: ids, note: "Three")), as: SelectionPage.self)
        try await check(named.table, [0, 2], in: home)
    }

    @Test func accountsAndBills() async throws {
        let home = try await home()
        let accounts = try await home.open(.accounts, as: AccountsPage.self)
        // It is read after the accounts, and a column shows it.
        await home.wait("when each was synced") { home.session.sync?.connections.isEmpty == false }
        // Headings are selected with the rest and are no accounts.
        try await check(
            accounts.table, IndexSet(0..<accounts.table.table.numberOfRows), in: home)
        let bills = try await home.open(.bills, as: BillsPage.self)
        await home.wait("the rows") { bills.table.table.numberOfRows > 2 }
        try await check(bills.table, IndexSet(0..<bills.table.table.numberOfRows), in: home)
    }

    @Test func spendingAndBudgets() async throws {
        let home = try await home()
        let page = try await home.open(.spending, as: SpendingPage.self)
        // The figures that Change compares with are read after the rows.
        let hasChanges = { page.model.rows.contains { $0.difference != nil } }
        await home.wait("the rows") { page.table.table.numberOfRows > 2 && hasChanges() }
        try await check(page.table, [0, 1], in: home)
        home.window.showView(SpendingView.payees.rawValue)
        await home.wait("the payees") {
            page.model.query.view == .payees && home.window.canPerform(.printPage) && hasChanges()
        }
        try await check(page.table, [0, 1], in: home)
        let budgets = try await home.open(.budgets, as: BudgetsPage.self)
        await home.wait("the lines") { budgets.table.table.numberOfRows > 2 }
        try await check(budgets.table, [1, 2, 3], in: home)
    }

    @Test func holdingsAndLots() async throws {
        let home = try await home(.investments)
        let page = try await home.open(.investments, as: InvestmentsPage.self)
        let view = try #require(page.current as? HoldingsController)
        await home.wait("the rows") { view.table.table.numberOfRows > 3 }
        try await check(
            view.table, IndexSet(0..<view.table.table.numberOfRows), in: home)
        let holding = try await home.open(
            .holding(account: InvestmentsHarness.plan, symbol: "EXTM"), as: HoldingPage.self)
        await home.wait("the lots") { holding.lists.lots.table.numberOfRows > 1 }
        await home.wait("the benchmark's name") {
            holding.lists.lots.reportColumns.contains { $0.title == "S&P 500 (SPY)" }
        }
        try await check(holding.lists.lots, [0, 1], in: home)
    }

    /// Export… is the server's own file there, so these are compared with what the rows hold.
    @Test func taxSalesAndLots() async throws {
        let home = try await home(.investmentsTax)
        let page = try await home.open(.investments, as: InvestmentsPage.self)
        page.currentView = "tax"
        let view = try #require(page.current as? TaxController)
        await home.wait("the tax view") {
            view.lists.unsold.rows.count > 1 && view.lists.sold.rows.count > 1
        }
        for (table, columns) in [
            (view.lists.sold, TaxLists.soldColumns), (view.lists.unsold, TaxLists.unsoldColumns),
        ] {
            table.table.selectRowIndexes([0, 1], byExtendingSelection: false)
            let rows = try await drop(table, in: home)
            #expect(rows.count == 3, "\(table.exportName)")
            let kinds = Dictionary(uniqueKeysWithValues: table.reportColumns.map { ($0.title, $0) })
            #expect(kinds.count >= columns.count - 1)
            for row in rows.dropFirst() {
                for (title, text) in zip(try #require(rows.first), row) where !text.isEmpty {
                    guard kinds[title]?.kind == .figure else { continue }
                    #expect(
                        Decimal(string: text) != nil && !text.contains("$"), "\(title): \(text)")
                }
            }
            #expect(home.window.canPerform(.share))
            let request = try #require(home.window.sharedTable?.choices?.shareRequest)
            #expect(request.table === table.table)
            table.table.deselectAll(nil)
        }
        view.lists.sold.table.selectRowIndexes([0, 1], byExtendingSelection: false)
        let sold = try await drop(view.lists.sold, in: home)
        let day = try #require(sold.first?.firstIndex(of: TaxColumn.sold.title))
        #expect(sold.dropFirst().allSatisfy { $0[day].wholeMatch(of: /\d{4}-\d\d-\d\d/) != nil })
    }

    // MARK: More than is read

    private func long(_ backend: SyntheticBackend) async throws -> (PrintHarness, AccountPage) {
        let home = try await PrintHarness(backend: backend)
        let page = try await home.open(
            .account(try home.account("Everyday Checking"), transaction: nil),
            as: AccountPage.self)
        await home.wait("the first rows") { page.table.rows[0] != nil }
        try #require(!page.table.rows.isComplete)
        return (home, page)
    }

    @Test func selectAllReadsTheRest() async throws {
        let (home, page) = try await long(SyntheticBackend(rows: 700))
        page.table.table.selectAll(nil)
        #expect(!page.table.canCopy, "a part would pass for all")
        let writers = (0..<page.table.table.numberOfRows).compactMap {
            page.table.dragWriter(forRow: $0)
        }
        // The label under the pointer counts them.
        #expect(writers.count == 1 && page.table.selectedCount == page.model?.total)
        let drag = try #require(writers.first as? TableDrag)
        // No text either: it would be a part.
        #expect(!drag.writableTypes(for: NSPasteboard(name: .drag)).contains(.string))
        let all = try await home.export()
        #expect(try await file(of: drag, in: home) == all)
        // All but one.
        page.table.table.deselectRow(2)
        let rest = try await file(
            of: try #require(page.table.dragWriter(forRow: 0) as? TableDrag), in: home)
        #expect(rest == Array(all[0...2] + all[4...]))
    }

    /// Shift-click far down: the rows in between were never on screen.
    @Test func aRangePastWhatIsReadHasEveryRow() async throws {
        let (home, page) = try await long(SyntheticBackend(rows: 700))
        let last = try #require((0..<page.table.rows.count).last { page.table.rows[$0] == nil })
        page.table.table.selectRowIndexes(IndexSet(3...last), byExtendingSelection: false)
        #expect(!page.table.canCopy)
        let drag = try #require(page.table.dragWriter(forRow: 3) as? TableDrag)
        let all = try await home.export()
        #expect(try await file(of: drag, in: home) == Array(all[0...0] + all[4...(last + 1)]))
    }

    @Test func aFailedReadLeavesNoFileAndIsSaid() async throws {
        let backend = SyntheticBackend(rows: 700)
        let (home, page) = try await long(backend)
        page.table.table.selectAll(nil)
        backend.answer("/transactions/selection/totals") { _ in
            APIAnswer(status: 500, body: Data(#"{"detail":"The server is resting."}"#.utf8))
        }
        let url = home.folder.appending(path: "short.csv")
        let drag = try #require(page.table.dragWriter(forRow: 0) as? TableDrag)
        #expect(await write(drag, to: url) != nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        await home.wait("it says so") { home.window.window?.attachedSheet != nil }
    }

    // MARK: Services

    @Test func aServiceGetsTheSelectionAsCopyHasIt() async throws {
        let bench = Bench()
        bench.table.setRows(Entry.many(0..<5))
        let view = bench.view as NSView
        func takes(_ sent: NSPasteboard.PasteboardType?, _ back: NSPasteboard.PasteboardType?)
            -> Bool
        { view.validRequestor(forSendType: sent, returnType: back) as? NSView === view }
        #expect(!takes(.string, nil), "nothing is selected")
        bench.view.selectRowIndexes([1, 3], byExtendingSelection: false)
        #expect(takes(.string, nil))
        #expect(!takes(.string, .string), "the rows are not replaced by a service's text")
        #expect(!takes(.png, nil))
        let board = NSPasteboard(name: .init("services-test"))
        defer { board.releaseGlobally() }
        let table = try #require(view as? any NSServicesMenuRequestor)
        #expect(table.writeSelection?(to: board, types: [.string]) == true)
        #expect(
            board.string(forType: .string)
                == "2026-12-01\tPayee 1\t-1.50\n2026-12-01\tPayee 3\t-3.50")
    }
}
