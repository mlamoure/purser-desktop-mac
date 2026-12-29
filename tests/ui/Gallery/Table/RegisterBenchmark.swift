import AppKit
import PurserKit

/// The account page's register at 50,000 rows: its own columns, over the page's model, which reads
/// the rows from the synthetic household a page at a time.
extension TableBenchmark {
    func runRegister() async {
        let household = await Task.detached { SyntheticBackend(rows: Self.rows) }.value
        let session = AppSession(household: household)
        session.start()
        await wait { session.today != nil && !session.accounts.isEmpty }
        guard let id = session.accounts.first(where: { $0.name == "Everyday Checking" })?.id,
            let model = AccountPageModel(account: id, session: session)
        else { fatalError("the synthetic household has no register") }
        let table = TableController<RegisterItem>(
            name: "bench.register",
            columns: RegisterColumns.make(
                showsBalances: { model.order.showsBalances }, showsMemos: { true },
                chip: { _ in nil }, onMark: { _ in }),
            children: { $0.lines })
        table.typeSelect = { $0.words.name }
        table.spoken = { $0.spoken }
        table.rowMenu = { _ in NSMenu() }
        table.onNeedRows = { model.read($0) }
        table.onSelect = { _ in }
        table.linesPerRow = 2
        func show(_ rows: [RegisterTransaction], at offset: Int) {
            guard let context = model.context, let total = model.list?.total else { return }
            table.setPage(
                rows.map { RegisterItem($0, canWrite: true, in: context) }, at: offset,
                total: total)
        }
        model.onFailure = { table.rowsNotRead($0) }
        model.onList = { _ in table.forgetRows() }
        model.start()
        await wait { model.total != nil && model.context != nil }
        // The table has its rows once it is in the window, as on the page: without a size, every
        // row counts as visible.
        model.onPage = { show($0.rows, at: $0.offset) }
        await run("register", table) {
            for page in model.list?.pagesRead ?? [] { show(page.rows, at: page.offset) }
        } more: {
            for order in [RegisterOrder(.amount), RegisterOrder(.payee), RegisterOrder()] {
                model.order = order
                await self.settle("sort", model)
            }
            for text in ["coffee", ""] {
                model.filters.search = text
                await self.settle("search", model)
            }
        }
        model.pause()
    }

    /// What reaches the screen while the list is read anew, and how long until its first rows.
    private func settle(_ step: String, _ model: AccountPageModel) async {
        let start = ContinuousClock.now
        await wait { model.total != nil }
        record("register", "\(step) until read", [(ContinuousClock.now - start) / .milliseconds(1)])
        record("register", "\(step) interval", await frames(60) { _ in }.intervals)
    }

    private func wait(until isTrue: () -> Bool) async {
        for _ in 0..<3_000 where !isTrue() { try? await Task.sleep(for: .milliseconds(5)) }
    }
}
