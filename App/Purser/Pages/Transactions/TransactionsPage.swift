import AppKit
import PurserKit
import SwiftUI

/// Every account's transactions in one continuous table, under the web's filters.
final class TransactionsPage: TransactionRowsPage, Page {
    let model: TransactionsModel?
    /// What the link that opened the page asked for.
    let linked: TransactionFilters
    private lazy var filterButton = makeFilterButton()
    private var following: Task<Void, Never>?

    init(route: Route, context: PageContext) {
        var filters = TransactionFilters()
        if case .transactionsMatching(let asked) = route { filters = asked }
        linked = filters
        model = TransactionsModel(filters: filters, session: context.session)
        super.init(
            name: "transactions", context: context,
            parts: model.map {
                Parts(
                    accounts: $0.accounts, asker: $0.asker, changes: $0.changes,
                    editors: $0.editors)
            })
        table.onNeedRows = { [weak self] in self?.model?.read($0) }
        table.onChoose = { [weak self] in self?.model?.keepSelection() }
        table.onSort = { [weak self] _, _ in self?.takeOrder() }
        table.offerRows = { [weak self] in self?.offer($0) }
    }

    deinit { following?.cancel() }

    // MARK: Page

    var pageTitle: String { Route.transactions.title }

    var pageSubtitle: String? {
        guard let model, let id = model.filters.account else { return "Every account" }
        return model.accounts.account(id: id).map(RowAccounts.label)
    }

    var views: [PageView] {
        RegisterView.allCases.map { PageView(id: $0.rawValue, title: $0.title) }
    }

    var currentView: String? {
        get { model?.filters.rows.view.rawValue }
        set {
            if let view = newValue.flatMap(RegisterView.init) { model?.filters.rows.view = view }
        }
    }

    var toolbarCommands: [CommandID] { [] }
    var toolbarFilter: NSView? { filterButton }
    var filterPanel: NSViewController? {
        model.map {
            TransactionsFilterButton(model: $0, session: session).filterPanel(session.values)
        }
    }
    var searchMenu: NSMenu? { AccountPage.searchHelp }

    var agentFilters: JSONValue? { model.map { $0.filters.described(order: $0.order) } }

    func search(_ text: String) { model?.search(text) }

    // MARK: Views

    override func viewDidLoad() {
        super.viewDidLoad()
        guard let model else { return }
        show(
            header: TransactionsHeader(
                model: model, session: session, notes: editing.notes,
                clear: { [weak self] in self?.clearFilters() },
                open: { [context] in
                    context.navigator.go(.account($0.account, transaction: $0.id))
                }),
            label: "Filters")
        takeOrder()
        connectModel()
        model.start()
        follow()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        model?.resume()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        model?.pause()
    }

    private func makeFilterButton() -> NSView? {
        guard let model else { return nil }
        let button = NSHostingView(
            rootView: TransactionsFilterButton(model: model, session: session))
        button.sizingOptions = [.intrinsicContentSize]
        return button
    }

    /// The window's subtitle and the empty table's words follow the model.
    private func follow() {
        struct Seen: Equatable, Sendable {
            let filters: TransactionFilters
            let isReady: Bool
            let problem: ErrorWords?
            let total: Int?
            let suggestion: String?
        }
        following = Task { [weak self, model] in
            for await _ in Observations({
                Seen(
                    filters: model?.filters ?? TransactionFilters(),
                    isReady: model?.accounts.isReady ?? false, problem: model?.listProblem,
                    total: model?.total, suggestion: model?.didYouMean)
            }) {
                guard let self else { return }
                explainEmpty()
                context.navigator.pageChanged()
            }
        }
    }

    // MARK: Rows

    /// The order the table shows, which it remembers, is what the server is asked.
    func takeOrder() {
        var order = RegisterOrder()
        if let sort = table.sort, let key = RegisterOrder.Key(rawValue: sort.column) {
            order = RegisterOrder(key, ascending: sort.ascending)
        } else {
            table.show(TableSort(column: order.key.rawValue, ascending: order.ascending))
        }
        model?.order = order
    }

    private func connectModel() {
        guard let model else { return }
        model.onList = { [weak self] keepsSelection in
            // Rows of another list are not the ones that were chosen.
            if !keepsSelection { self?.table.table.deselectAll(nil) }
            self?.table.forgetRows()
        }
        model.onPage = { [weak self] in self?.show($0.rows, at: $0.offset, of: $0.total) }
        model.onContext = { [weak self] in self?.drawRows() }
        model.onFailure = { [weak self] in self?.table.rowsNotRead($0) }
        model.onReveal = { [weak self] in self?.table.select($0, scroll: true) }
        shown.change = { [weak model] in
            $0.line == nil ? model?.change(on: $0.row, in: $0.context) : nil
        }
        model.onGlow = { [weak self] in self?.table.glow($0, isLit: $1) }
        model.onTotals = { [weak self] in self?.table.refreshStatus() }
    }

    private func show(_ rows: [RegisterTransaction], at offset: Int, of total: Int) {
        guard let model else { return }
        table.setPage(
            rows.compactMap { item(model.filters.shown($0)) }, at: offset, total: total)
    }

    override func drawRows() {
        guard parts?.accounts.isReady == true else { return }
        renewWriting()
        table.rewrite()
    }

    /// Why there are no rows, with the one thing that helps.
    private func explainEmpty() {
        guard let model else { return }
        if let problem = model.listProblem {
            table.show(empty: problem.sentence, button: ("Try Again", { model.tryAgain() }))
        } else if model.total == nil || !model.accounts.isReady {
            table.show(empty: "")
        } else if let suggestion = model.didYouMean {
            table.show(
                empty: "No transactions match. Did you mean “\(suggestion)”?",
                button: (
                    "Search for “\(suggestion)”",
                    { [weak self] in self?.context.navigator.search(for: suggestion) }
                ))
        } else if model.filters.isNarrowed {
            table.show(
                empty: "No transactions match.",
                button: ("Clear Filters", { [weak self] in self?.clearFilters() }))
        } else {
            table.show(empty: "No transactions match.")
        }
    }

    private func clearFilters() {
        model?.clearFilters()
        context.navigator.search(for: "")
    }

    // MARK: A new row

    override var canAdd: Bool { model?.editors.canAdd == true }
    override var whyNotAdd: String? {
        guard let model, model.accounts.isReady, model.editors.choices.choices.isEmpty
        else { return nil }
        return "No account takes new transactions."
    }
    /// The account the list is narrowed to, while it is open.
    override var newEditor: RegisterEditor? {
        model.flatMap { model in model.filters.account.flatMap(model.editors.editor(forNewOn:)) }
    }
    override var accountEditors: AccountEditors? { model?.editors }

    override func reveal(_ id: String, on day: LedgerDay, account: String) {
        model?.reveal(.init(id: id, account: account))
    }

    override func readAgain(_ now: (id: String, day: LedgerDay)?) {
        model?.tryAgain()
        // Where it is not in view, nothing says so: it is not the person's new row.
        if let now { model?.reveal(now.id) }
    }

    // MARK: The selection

    override var totals: SelectionTotaller.State { model?.totals ?? .none }

    override func selectionChanged() { model?.select(picked()) }

    /// Most of a long list is asked for by what is left out of it, never by thousands of names.
    func picked() -> SelectionTotals.Picked {
        if let except = table.everyRowExcept { return .allExcept(except) }
        let ids = Set(selectedRows.map(\.row.id))
        guard let list = model?.list, let total = list.total, ids.count > 200,
            ids.count * 2 > total
        else { return .rows(ids) }
        let read = Set(list.pagesRead.flatMap(\.rows).map(\.id))
        return read.count == total ? .allExcept(read.subtracting(ids)) : .rows(ids)
    }
}

extension TransactionsPage: CommandChecking {
    func canPerform(_ command: CommandID) -> Bool {
        guard let model else { return false }
        return switch command {
        case .showVoided: true
        case .findNext: !model.filters.rows.search.isEmpty && (model.total ?? 0) > 0
        case .useSelectionForFind: selectedRows.count == 1
        default: canPerformOnRows(command)
        }
    }

    func commandTitle(_ command: CommandID) -> String? { titleOnRows(command) }
    func commandStatus(_ command: CommandID) -> CommandStatus? { statusOnRows(command) }

    func isOn(_ command: CommandID) -> Bool {
        switch command {
        case .showMemos: shown.showsMemos
        case .showVoided: model?.filters.rows.showsVoided == true
        default: false
        }
    }

    func perform(_ command: CommandID) {
        switch command {
        case .showVoided: model?.filters.rows.showsVoided.toggle()
        case .findNext: table.selectNextTransaction()
        case .useSelectionForFind:
            if let name = selectedRows.first?.words.name {
                context.navigator.search(for: AccountPage.searchText(for: name))
            }
        default: performOnRows(command)
        }
    }
}
