import AppKit
import PurserKit

// The register: the model's rows in the table, and the selection back in the model.

extension AccountPage {
    func setUpTable() {
        table.rowWords = ("transaction", "transactions")
        table.table.setAccessibilityLabel("Transactions")
        table.exportName = session.title(of: .account(id, transaction: nil))
        table.offerRows = { [weak self] in self?.offer($0) }
        table.typeSelect = { $0.words.name }
        shown.change = { [weak self] in
            $0.line == nil ? self?.model?.change(on: $0.row, in: $0.context) : nil
        }
        table.spoken = { [shown] in
            [$0.spoken, shown.change?($0)].compactMap(\.self).joined(separator: ", ")
        }
        table.errorWords = { ErrorWords($0).sentence }
        table.onNeedRows = { [weak self] in self?.model?.read($0) }
        table.onSort = { [weak self] _, _ in self?.takeOrder() }
        table.onSelect = { [weak self] _ in self?.selectionChanged() }
        table.onChoose = { [weak self] in self?.model?.keepSelection() }
        table.onPreview = { [weak self] in self?.showDetails(of: $0) }
        table.statusText = { [weak self] _ in self?.totalWords() ?? "" }
        table.rowMenu = { [weak self] in self?.menu(for: $0) }
        if let editors = AccountSlots.editors {
            table.editors = { [weak self] item in self.flatMap { editors($0, item) } }
        }
        if let open = AccountSlots.open {
            table.onOpen = { [weak self] item in self.map { open($0, item) } }
        }
        if let chip = AccountSlots.chip {
            shown.chip = { [weak self] item in self.flatMap { chip($0, item) } }
        }
        shown.showsMemos = showsMemos
        table.linesPerRow = shown.showsMemos ? 2 : 1
    }

    /// Memos are shown on every account or on none.
    var showsMemos: Bool {
        get { session.showsMemos }
        set { session.showsMemos = newValue }
    }

    /// The order the table shows, which it remembers for each account, is what the server is asked.
    func takeOrder() {
        var order = RegisterOrder()
        if let sort = table.sort, let key = RegisterOrder.Key(rawValue: sort.column) {
            order = RegisterOrder(key, ascending: sort.ascending)
        } else {
            table.show(TableSort(column: order.key.rawValue, ascending: order.ascending))
        }
        shown.showsBalances = order.showsBalances
        model?.order = order
    }

    func connectModel() {
        guard let model else { return }
        model.onList = { [weak self] keepsSelection in
            guard let self else { return }
            Timing.untilDrawn("List")
            waiting = Timing.posts.beginInterval("Waiting", id: Timing.posts.makeSignpostID())
            // Rows of another list are not the ones that were chosen.
            if !keepsSelection { table.table.deselectAll(nil) }
            // A linked row is found in the usual order, whatever the table remembered.
            let order = model.order
            shown.showsBalances = order.showsBalances
            if table.sort?.column != order.key.rawValue || table.sort?.ascending != order.ascending
            {
                table.show(TableSort(column: order.key.rawValue, ascending: order.ascending))
            }
            table.forgetRows()
        }
        model.onPage = { [weak self] page in self?.show(page.rows, at: page.offset, of: page.total)
        }
        model.onContext = { [weak self] in
            guard let self, let writing, let context = model.context else { return }
            writing.change(to: context, canWrite: session.person?.canWrite != false)
            table.rewrite()
        }
        model.onFailure = { [weak self] in self?.table.rowsNotRead($0) }
        model.onReveal = { [weak self] in
            self?.table.select($0, scroll: true)
            self?.meetAwaited()
        }
        model.onGlow = { [weak self] in self?.table.glow($0, isLit: $1) }
        model.onTotals = { [weak self] in
            Timing.untilDrawn("Total")
            self?.table.refreshStatus()
        }
    }

    private func show(_ rows: [RegisterTransaction], at offset: Int, of total: Int) {
        guard let context = model?.context else { return }
        if let waiting { Timing.posts.endInterval("Waiting", waiting) }
        waiting = nil
        Timing.untilDrawn("Rows")
        let writing =
            writing
            ?? RegisterWriting(context, canWrite: session.person?.canWrite != false)
        self.writing = writing
        table.setPage(rows.map { RegisterItem($0, writing) }, at: offset, total: total)
    }

    /// Why there are no rows, with the one thing that helps.
    func explainEmpty() {
        guard let model else { return }
        if let problem = model.listProblem ?? (model.account == nil ? model.problem : nil) {
            table.show(empty: problem.sentence, button: ("Try Again", { model.tryAgain() }))
        } else if model.total == nil || model.account == nil {
            table.show(empty: "")
        } else if let suggestion = model.didYouMean {
            table.show(
                empty: "No transactions match. Did you mean “\(suggestion)”?",
                button: (
                    "Search for “\(suggestion)”",
                    { [weak self] in self?.context.navigator.search(for: suggestion) }
                ))
        } else {
            let words = model.filters.emptyWords(hasFeed: model.account?.hasFeed == true)
            if model.filters.isNarrowed {
                table.show(
                    empty: words, button: ("Clear Filters", { [weak self] in self?.clearFilters() })
                )
            } else {
                table.show(empty: words)
            }
        }
    }

    func clearFilters() {
        guard let model else { return }
        model.filters = RegisterFilters(view: model.filters.view)
        context.navigator.search(for: "")
    }

    // MARK: Selection

    /// The transactions that are selected, each once: a split's line stands for its transaction.
    /// Kept, because each command of the toolbar asks several times, and after Select All each
    /// time would go through 50,000 rows.
    var selectedRows: [RegisterItem] {
        let items = table.selection
        if let keptRows, keptRows.selection == table.selectionsFound { return keptRows.rows }
        let rows = Self.transactions(items)
        keptRows = (table.selectionsFound, rows)
        return rows
    }

    static func transactions(_ items: [RegisterItem]) -> [RegisterItem] {
        guard items.contains(where: { $0.line != nil }) else { return items }
        var seen = Set<String>()
        return items.filter { seen.insert($0.row.id).inserted }
    }

    private func selectionChanged() {
        meetAwaited()
        model?.select(picked())
        view.window?.toolbar?.validateVisibleItems()
    }

    /// Most of a long list is asked for by what is left out of it, never by thousands of names.
    func picked() -> SelectionTotals.Picked {
        if let except = table.everyRowExcept { return .allExcept(except) }
        let count = table.table.numberOfRows
        if table.rows.isComplete, count > 200, table.table.selectedRowIndexes.count == count {
            return .allExcept([])
        }
        let ids = Set(selectedRows.map(\.row.id))
        guard let list = model?.list, let total = list.total, ids.count > 200,
            ids.count * 2 > total
        else { return .rows(ids) }
        let read = Set(list.pagesRead.flatMap(\.rows).map(\.id))
        return read.count == total ? .allExcept(read.subtracting(ids)) : .rows(ids)
    }

    private func totalWords() -> String {
        var help: String?
        defer { table.statusLine.toolTip = help }
        switch model?.totals {
        case .adding: return "Adding up…"
        case .total(let totals):
            if totals.withoutAmount > 0 { help = SelectionTotals.notAdded }
            return totals.words(session.values)
        case .failed(let sentence): return sentence
        case .some(.none), nil: return ""
        }
    }

    func findNext() { table.selectNextTransaction() }
}

extension TableController<RegisterItem> {
    /// The next or the first row of what was searched for.
    func selectNextTransaction() {
        let view = table
        let count = view.numberOfRows
        guard count > 0 else { return }
        var next = view.selectedRowIndexes.last.map { $0 + 1 } ?? 0
        // The lines of a split are part of the row that was found.
        while next < count, outline?.level(forRow: next) ?? 0 > 0 { next += 1 }
        if next >= count { next = 0 }
        view.selectRowIndexes([next], byExtendingSelection: false)
        view.scrollRowToVisible(next)
    }
}

extension AppSession {
    /// One choice for every list of transactions.
    var showsMemos: Bool {
        get { preferences.bool(forKey: "register.showsMemos") }
        set { preferences.set(newValue, forKey: "register.showsMemos") }
    }
}
