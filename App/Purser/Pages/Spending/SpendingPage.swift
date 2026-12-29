import AppKit
import PurserKit
import SwiftUI

/// Spending: what came in, what went out and where it went, for a period.
///
/// Categories and payees are a table each, with their own order and selection; one is on screen.
final class SpendingPage: NSViewController, Page {
    typealias Table = TableController<SpendingRow>

    let context: PageContext
    let model: SpendingPageModel
    let categories: Table
    let payees: Table
    var session: AppSession { context.session }
    /// What a menu was opened on, while one of its agent commands is performed.
    var pointedAt: AgentAnchor?

    private let header = NSView()
    private let list = NSView()
    private var headerHeight: NSLayoutConstraint?
    private var emptyView: NSView?
    private lazy var toolbarView = makeToolbarView()
    private var following: Task<Void, Never>?
    private var dimming: Task<Void, Never>?
    /// The ids of every category's line, to notice that an open one got other lines.
    private var shape: [SpendingRow.ID] = []
    /// The category the route asks for, until its row is selected.
    var landing: String?
    /// Rows of the restored window to select once they are listed, for as long as it shows what it
    /// was restored to.
    var awaited: (ids: Set<SpendingRow.ID>, query: SpendingQuery)?

    init(route: Route, context: PageContext) {
        self.context = context
        var query = SpendingQuery()
        if case .spendingMatching(let asked) = route { query = asked }
        guard let model = SpendingPageModel(query: query, session: context.session) else {
            fatalError("a page is only made while there is a server")
        }
        self.model = model
        landing = query.category
        let values = context.session.values
        let defaults = context.session.preferences
        categories = TableController(
            name: "spending.categories",
            columns: SpendingColumns.make(naming: "Category", values: values),
            children: \.children, defaults: defaults)
        payees = TableController(
            name: "spending.payees",
            columns: SpendingColumns.make(naming: "Payee", values: values), defaults: defaults)
        super.init(nibName: nil, bundle: nil)
        setUp(categories, "Spending by Category", ("category", "categories"))
        setUp(payees, "Spending by Payee", ("payee", "payees"))
        payees.statusText = { [weak self] _ in self?.model.leftOut ?? "" }
        for (name, action) in [
            (NSOutlineView.itemDidExpandNotification, #selector(rowOpened)),
            (NSOutlineView.itemDidCollapseNotification, #selector(rowClosed)),
        ] {
            NotificationCenter.default.addObserver(
                self, selector: action, name: name, object: categories.outline)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit {
        following?.cancel()
        dimming?.cancel()
    }

    private func setUp(_ table: Table, _ label: String, _ words: (one: String, many: String)) {
        table.table.setAccessibilityLabel(label)
        table.exportName = label
        table.offerRows(counted: words.many) { [weak self, weak table] in
            self?.lines($0, of: table)
        }
        table.rowWords = words
        table.isTotal = { $0.kind == .total }
        table.typeSelect = \.name
        table.spoken = { [session] in $0.spoken(session.values) }
        table.onSelect = { [weak self] _ in
            self?.view.window?.toolbar?.validateVisibleItems()
        }
        table.onOpen = { [weak self] row in
            self?.open(
                row, inTab: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
        }
        table.rowMenu = { [weak self] in self?.menu(for: $0) }
        // The server's own order, with its arrow.
        if table.sort == nil { table.show(TableSort(column: "amount", ascending: false)) }
    }

    // MARK: Views

    /// The table on screen.
    var table: Table { model.query.view == .categories ? categories : payees }

    override func loadView() {
        let view = NSView()
        self.view = view
        addChild(categories)
        addChild(payees)
        for part in [header, list] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
            NSLayoutConstraint.activate([
                part.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                part.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ])
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            list.topAnchor.constraint(equalTo: header.bottomAnchor),
            list.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        fillHeader()
    }

    private func fillHeader() {
        let content = NSHostingView(
            rootView: SpendingHeader(
                model: model, session: session,
                actions: SpendingHeader.Actions(
                    openMonth: { [model] in model.chooseMonth(of: $0) },
                    ask: { [weak self] in
                        guard let self else { return }
                        ask($0, about: model.chartAnchor)
                    },
                    clear: { [model] in model.query.accounts = AccountFilter() },
                    heightChanged: { [weak self] in self?.headerHeight?.constant = $0 })))
        // A wide view's own size has every line unbroken.
        content.sizingOptions = []
        content.setAccessibilityLabel("Figures and Months")
        let edge = NSBox()
        edge.boxType = .separator
        for part in [content, edge] {
            part.translatesAutoresizingMaskIntoConstraints = false
            header.addSubview(part)
            NSLayoutConstraint.activate([
                part.leadingAnchor.constraint(equalTo: header.leadingAnchor),
                part.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            ])
        }
        let height = content.heightAnchor.constraint(equalToConstant: 80)
        headerHeight = height
        NSLayoutConstraint.activate([
            height,
            content.topAnchor.constraint(equalTo: header.topAnchor),
            edge.topAnchor.constraint(equalTo: content.bottomAnchor),
            edge.bottomAnchor.constraint(equalTo: header.bottomAnchor),
        ])
    }

    private func makeToolbarView() -> NSView {
        let view = NSHostingView(rootView: SpendingToolbar(model: model, session: session))
        view.sizingOptions = [.intrinsicContentSize]
        return view
    }

    /// Only the table that is asked for is in the page, so that the keyboard finds no other.
    private func placeTable() {
        let new = table.view
        guard new.superview !== list else { return }
        let hadKeyboard = list.subviews.contains { holdsKeyboard($0) }
        for old in list.subviews { old.removeFromSuperview() }
        new.translatesAutoresizingMaskIntoConstraints = false
        list.addSubview(new)
        NSLayoutConstraint.activate([
            new.topAnchor.constraint(equalTo: list.topAnchor),
            new.leadingAnchor.constraint(equalTo: list.leadingAnchor),
            new.trailingAnchor.constraint(equalTo: list.trailingAnchor),
            new.bottomAnchor.constraint(equalTo: list.bottomAnchor),
        ])
        if hadKeyboard { view.window?.makeFirstResponder(table.table) }
    }

    private func holdsKeyboard(_ part: NSView) -> Bool {
        (view.window?.firstResponder as? NSView)?.isDescendant(of: part) == true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        placeTable()
        follow()
        model.start()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        model.resume()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        model.pause()
    }

    // MARK: Following the model

    private func follow() {
        struct Seen: Equatable, Sendable {
            let query: SpendingQuery
            let period: String?
            let rows: [SpendingRow]
            let isStale: Bool
            let empty: String?
            let leftOut: String?
            let isEmpty: Bool
            let canStep: [Bool]
        }
        following = Task { [weak self, model] in
            for await seen in Observations({
                Seen(
                    query: model.query, period: model.periodWords, rows: model.rows,
                    isStale: model.isStale(model.query.view),
                    empty: model.emptyWords(of: model.query.view), leftOut: model.leftOut,
                    isEmpty: model.isEmpty,
                    canStep: [false, true].map { model.step(forward: $0) != nil })
            }) {
                guard let self else { return }
                show(empty: seen.isEmpty)
                placeTable()
                show(seen.rows)
                table.show(empty: seen.empty ?? "")
                dim(seen.isStale)
                context.navigator.pageChanged()
            }
        }
    }

    private func show(_ rows: [SpendingRow]) {
        table.setRows(rows)
        guard table === categories else { return }
        // The table looks for new lines under its top rows only, and a sub-category can open too.
        var ids: [SpendingRow.ID] = []
        func add(_ rows: [SpendingRow]) {
            for row in rows {
                ids.append(row.id)
                add(row.children ?? [])
            }
        }
        add(rows)
        if ids != shape {
            shape = ids
            categories.change { _ in .structure }
        }
        selectAwaited()
    }

    /// Selects what the route or the restored window asks for, once.
    private func selectAwaited() {
        guard model.rows.contains(where: { $0.kind == .total }) else { return }
        if let path = landing {
            landing = nil
            // One under another is in its row until that is opened.
            let row = model.rows.first { $0.id == path || path.hasPrefix($0.id + ".") }
            if let row { categories.select(row.id, scroll: true) }
        }
        guard let awaited, awaited.query == model.query else {
            awaited = nil
            return
        }
        for id in awaited.ids {
            guard let node = categories.node(id), let line = categories.tableRow(of: node)
            else { continue }
            self.awaited?.ids.remove(id)
            categories.table.selectRowIndexes([line], byExtendingSelection: true)
        }
    }

    /// Rows of an earlier choice are dimmed, once their successors are a moment late.
    private func dim(_ isStale: Bool) {
        dimming?.cancel()
        dimming = nil
        guard isStale else {
            categories.scrollView.alphaValue = 1
            payees.scrollView.alphaValue = 1
            return
        }
        dimming = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.table.scrollView.alphaValue = 0.45
        }
    }

    private func show(empty isEmpty: Bool) {
        header.isHidden = isEmpty
        list.isHidden = isEmpty
        guard isEmpty != (emptyView != nil) else { return }
        emptyView?.removeFromSuperview()
        emptyView = nil
        guard isEmpty else { return }
        let content = NSHostingView(
            rootView: NoSpending(
                openTransactions: { [context] in context.navigator.go(.transactions) },
                openRules: { (NSApp.delegate as? AppDelegate)?.showSettings(pane: "rules") }))
        content.sizingOptions = []
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        emptyView = content
    }

    // MARK: Sub-categories

    private func path(in notification: Notification) -> String? {
        let node = notification.userInfo?["NSObject"] as? RowNode<SpendingRow>
        guard case .category(let path)? = node?.row?.kind else { return nil }
        return path
    }

    @objc private func rowOpened(_ notification: Notification) {
        guard let path = path(in: notification) else { return }
        // After the outline has opened it: the answer can be here already, and changes the lines.
        Task { [model] in model.open(path) }
    }

    @objc private func rowClosed(_ notification: Notification) {
        guard let path = path(in: notification) else { return }
        // A list that is drawn anew closes every row and opens them again.
        Task { [weak self] in
            guard let self, !categories.openPaths.contains(where: { $0.last == path }) else {
                return
            }
            model.close(path)
        }
    }

    // MARK: The window

    var pageTitle: String { Route.spending.title }
    var pageSubtitle: String? { model.periodWords }

    var views: [PageView] {
        SpendingView.allCases.map { PageView(id: $0.rawValue, title: $0.title) }
    }

    var currentView: String? {
        get { model.query.view.rawValue }
        set { if let view = newValue.flatMap(SpendingView.init) { model.query.view = view } }
    }

    var toolbarCommands: [CommandID] { [.previousPeriod, .nextPeriod] }
    var toolbarFilter: NSView? { toolbarView }
    var filterPanel: NSViewController? {
        SpendingToolbar(model: model, session: session)
            .filterPanel(session.values, isButton: false)
    }

    var filterMenu: [NSMenuItem] { SpendingToolbar(model: model, session: session).menuItems }

    /// The selected row; the months, while the keyboard is on them.
    var agentAnchors: [AgentAnchor] {
        if let pointedAt { return [pointedAt] }
        if isViewLoaded, holdsKeyboard(header) { return model.chartAnchor.map { [$0] } ?? [] }
        return table.selection.compactMap(model.anchor)
    }

    var agentAnchor: AgentAnchor? { agentAnchors.count == 1 ? agentAnchors[0] : nil }
    var agentFilters: JSONValue? { model.query.described }

    func search(_ text: String) { model.search = text }
}
