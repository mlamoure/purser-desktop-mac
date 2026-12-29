import AppKit
import PurserKit
import SwiftUI

/// The holdings, of every account on Investments or of one on its own page: the value over time,
/// and one outline of accounts, holdings and lots.
///
/// The model reads and the table shows. Its commands are in `HoldingsController+Commands.swift`.
final class HoldingsController: NSViewController, InvestmentView {
    typealias Table = TableController<HoldingsRow>

    let place: InvestmentPlace
    let model: HoldingsModel
    let table: Table
    var session: AppSession { place.context.session }
    var navigator: any Navigator { place.context.navigator }
    /// What a menu was opened on, while one of its commands is performed.
    var pointedAt: HoldingsRow?
    /// The figures' columns, in the order they stand.
    let shown = ShownColumns()
    /// The chart, while a command of its menu is performed.
    var pointedAtChart = false

    private let header = NSView()
    private var headerHeight: NSLayoutConstraint?
    private var emptyView: NSView?
    private var following: Task<Void, Never>?
    private var dimming: Task<Void, Never>?
    private var watching: [NSKeyValueObservation] = []
    /// The ids of every line, to notice that one deeper down came or went.
    private var shape: [HoldingsRow.ID] = []
    private let folds: Folds
    /// The groups and accounts that were listed before: a new one starts open.
    private var known: Set<HoldingsRow.ID> = []
    private struct Fitted: Equatable {
        let width: CGFloat
        let columns: Set<HoldingColumn>
    }
    private var fittedTo: Fitted?
    private var fittedRows: [HoldingsRow] = []
    /// Rows are opened and closed by the page and not by the person.
    private var isFolding = false

    init(_ place: InvestmentPlace) {
        self.place = place
        let session = place.context.session
        guard
            let model = HoldingsModel(
                account: place.account, choices: place.choices, session: session)
        else { fatalError("a page is only made while there is a server") }
        self.model = model
        let name = place.account.map { "holdings.\($0)" } ?? "holdings"
        folds = Folds(key: "\(name).folded", defaults: session.preferences)
        let order = Order()
        table = TableController(
            name: name,
            columns: HoldingsColumns.make {
                [weak model] in
                model?.change(on: $0)
            } isAscending: {
                order.isAscending()
            },
            children: \.children, defaults: session.preferences)
        super.init(nibName: nil, bundle: nil)
        order.isAscending = { [weak table] in table?.sort?.ascending ?? true }
        setUpTable()
    }

    /// Asked for while the table sorts, and there is no table yet when the columns are made.
    @MainActor private final class Order {
        var isAscending: () -> Bool = { true }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit {
        following?.cancel()
        dimming?.cancel()
    }

    private func setUpTable() {
        table.table.setAccessibilityLabel("Holdings")
        // Six columns beside the sidebar in the smallest window.
        table.table.intercellSpacing.width = 8
        // `fitColumns` gives the names what the figures leave.
        table.table.columnAutoresizingStyle = .noColumnAutoresizing
        // The table makes room for a scroll bar after the page has been laid out.
        table.scrollView.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(roomChanged), name: NSView.frameDidChangeNotification,
            object: table.scrollView.contentView)
        table.exportName = "Holdings"
        offerRows()
        table.isGroup = \.isHeading
        table.isTotal = { $0.kind == .total }
        table.typeSelect = \.name
        table.spoken = { [model] in
            [$0.spoken, model.change(on: $0)].compactMap(\.self).joined(separator: ", ")
        }
        model.onGlow = { [weak self] in self?.table.glow($0, isLit: $1) }
        table.onSelect = { [weak self] _ in
            self?.view.window?.toolbar?.validateVisibleItems()
        }
        table.onOpen = { [weak self] row in
            self?.open(
                row, inTab: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
        }
        table.onPreview = { [weak self] in self?.showDetails(of: $0) }
        table.rowMenu = { [weak self] in self?.menu(for: $0) }
        table.statusText = { [model, session] _ in
            model.choices.asOf.map { "as of \(session.values.day($0))" } ?? ""
        }
        for (name, action) in [
            (NSOutlineView.itemDidExpandNotification, #selector(rowOpened)),
            (NSOutlineView.itemDidCollapseNotification, #selector(rowClosed)),
        ] {
            NotificationCenter.default.addObserver(
                self, selector: action, name: name, object: table.outline)
        }
        table.columnSetItems = { [weak self] in self?.columnSetItems ?? [] }
        NotificationCenter.default.addObserver(
            self, selector: #selector(columnMoved), name: NSOutlineView.columnDidMoveNotification,
            object: table.table)
        // However a column is shown or hidden, the figures it needs are asked for.
        watching = table.table.tableColumns.map { column in
            column.observe(\.isHidden) { [weak self] _, _ in
                Task { @MainActor in
                    self?.readColumns()
                    self?.view.needsLayout = true
                }
            }
        }
        readColumns()
    }

    // MARK: Columns

    var shownColumns: Set<HoldingColumn> {
        Set(
            table.columnChoices.filter(\.isShown).compactMap { HoldingColumn(rawValue: $0.id) })
    }

    private func readColumns() {
        let ordered = table.table.tableColumns.filter { !$0.isHidden }
            .compactMap { HoldingColumn(rawValue: $0.identifier.rawValue) }
        if ordered != shown.ordered { shown.ordered = ordered }
        model.columns = Set(ordered)
    }

    @objc private func columnMoved(_ notification: Notification) { readColumns() }

    /// A width the person gave a column stays until the window or what is shown changes.
    private func fitColumns() {
        fittedTo = Fitted(width: table.visibleWidth, columns: shownColumns)
        HoldingsColumns.fit(table, to: model.rows)
    }

    private func fitIfNeeded() {
        let now = Fitted(width: table.visibleWidth, columns: shownColumns)
        if now != fittedTo { fitColumns() }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        fitIfNeeded()
    }

    /// Not at once: it is told of in the middle of a layout, which forgets what is asked of it then.
    @objc private func roomChanged() {
        Task { [weak self] in self?.fitIfNeeded() }
    }

    /// Shows these columns and no other, in this order.
    func show(_ columns: [HoldingColumn]) {
        // Shown first: the last column of a table cannot be hidden.
        let old = shownColumns
        for column in columns where !old.contains(column) { table.toggleColumn(column.rawValue) }
        for column in old.subtracting(columns) { table.toggleColumn(column.rawValue) }
        table.arrange(columns: columns.map(\.rawValue))
        fitColumns()
        readColumns()
    }

    // MARK: Views

    override func loadView() {
        let view = NSView()
        self.view = view
        addChild(table)
        for part in [header, table.view] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
            NSLayoutConstraint.activate([
                part.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                part.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ])
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            table.view.topAnchor.constraint(equalTo: header.bottomAnchor),
            table.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        fillHeader()
    }

    private func fillHeader() {
        let content = NSHostingView(
            rootView: HoldingsHeader(
                model: model, choices: model.choices, session: session, shown: shown,
                actions: HoldingsHeader.Actions(
                    columnSets: columnSetActions,
                    ask: { [weak self] in self?.askAboutChart($0) },
                    openPrices: {
                        (NSApp.delegate as? AppDelegate)?.showSettings(pane: "market-data")
                    },
                    importLots: importLots,
                    heightChanged: { [weak self] in self?.headerHeight?.constant = $0 })))
        // A wide view's own size has every line unbroken.
        content.sizingOptions = []
        content.setAccessibilityLabel("Value and Choices")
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

    /// On an account's page, once another part of the app can import them.
    private var importLots: (() -> Void)? {
        guard let account = place.account, let open = InvestmentSlots.importLots else { return nil }
        return { [weak self] in
            guard let self, let window = view.window else { return }
            open(account, nil, session, window)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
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
            let rows: [HoldingsRow]
            let empty: String?
            let isEmpty: Bool
            let isStale: Bool
            let benchmark: String?
            let subtitle: String?
            let canEdit: Bool
            let filters: JSONValue
        }
        following = Task { [weak self, model] in
            for await seen in Observations({
                Seen(
                    rows: model.rows, empty: model.emptyWords, isEmpty: model.isEmpty,
                    isStale: model.isStale, benchmark: model.benchmark, subtitle: model.subtitle,
                    canEdit: model.canEdit, filters: model.filters)
            }) {
                guard let self else { return }
                show(isEmpty: seen.isEmpty)
                show(seen.rows)
                model.compare()
                table.show(empty: seen.empty ?? "")
                table.table.tableColumn(
                    withIdentifier: .init(HoldingColumn.versusBenchmark.rawValue))?
                    .title =
                    seen.benchmark.map { "vs \($0)" } ?? HoldingColumn.versusBenchmark.title
                table.table.headerView?.needsDisplay = true
                if seen.rows != fittedRows {
                    fittedRows = seen.rows
                    fitColumns()
                }
                dim(seen.isStale && model.hasRead)
                navigator.pageChanged()
            }
        }
    }

    private func show(_ rows: [HoldingsRow]) {
        // Opened before they are listed, so that they never show closed.
        for path in headings(in: rows) where !known.contains(path.last!) {
            known.insert(path.last!)
            if !folds.contains(path.last!) { table.openPaths.insert(path) }
        }
        isFolding = true
        table.setRows(rows)
        // The table looks for new lines under its top rows only, and lots are further down.
        var ids: [HoldingsRow.ID] = []
        func add(_ rows: [HoldingsRow]) {
            for row in rows {
                ids.append(row.id)
                add(row.children ?? [])
            }
        }
        add(rows)
        if ids != shape {
            shape = ids
            table.change { _ in .structure }
        }
        isFolding = false
        showFolds()
    }

    /// The accounts and groups, by the ids that lead to them.
    private func headings(
        in rows: [HoldingsRow], under path: [HoldingsRow.ID] = []
    ) -> [[HoldingsRow.ID]] {
        rows.filter { $0.kind == .section || $0.kind == .account }.flatMap { row in
            [path + [row.id]] + headings(in: row.children ?? [], under: path + [row.id])
        }
    }

    /// While something is searched every account shows what was found in it.
    private func showFolds() {
        guard let outline = table.outline else { return }
        let isSearching = !model.search.isEmpty
        isFolding = true
        defer { isFolding = false }
        for id in headings(in: model.rows).compactMap(\.last) {
            guard let node = table.node(id) else { continue }
            let isOpen = isSearching || !folds.contains(id)
            guard isOpen != outline.isItemExpanded(node) else { continue }
            isOpen ? outline.expandItem(node) : outline.collapseItem(node)
        }
    }

    /// Figures of an earlier choice are dimmed, once their successors are a moment late.
    private func dim(_ isStale: Bool) {
        dimming?.cancel()
        dimming = nil
        guard isStale else {
            table.scrollView.alphaValue = 1
            return
        }
        dimming = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.table.scrollView.alphaValue = 0.45
        }
    }

    private func show(isEmpty: Bool) {
        header.isHidden = isEmpty
        table.view.isHidden = isEmpty
        guard isEmpty != (emptyView != nil) else { return }
        emptyView?.removeFromSuperview()
        emptyView = nil
        guard isEmpty else { return }
        let content = NSHostingView(rootView: NoInvestments())
        content.sizingOptions = []
        content.frame = view.bounds
        content.autoresizingMask = [.width, .height]
        view.addSubview(content)
        emptyView = content
    }

    // MARK: Folding

    private func row(in notification: Notification) -> HoldingsRow? {
        (notification.userInfo?["NSObject"] as? RowNode<HoldingsRow>)?.row
    }

    @objc private func rowOpened(_ notification: Notification) {
        guard let row = row(in: notification) else { return }
        if !isFolding { folds.set(row.id, folded: false) }
        // After the outline has opened it: the answer can be here already, and changes the lines.
        guard row.kind == .holding, let position = row.position else { return }
        Task { [model] in model.open(position) }
    }

    @objc private func rowClosed(_ notification: Notification) {
        guard !isFolding, let row = row(in: notification) else { return }
        // A list that is drawn anew closes every row and opens them again.
        Task { [weak self] in
            guard let self, !table.openPaths.contains(where: { $0.last == row.id }) else { return }
            if row.kind == .section || row.kind == .account {
                folds.set(row.id, folded: true)
            } else if row.kind == .holding, let position = row.position {
                model.close(position)
            }
        }
    }

    // MARK: What the page says

    var subtitle: String? { model.subtitle }
    var groups: [String] { model.groups }
    var toolbarCommands: [CommandID] { model.canEdit ? [.addPosition] : [] }

    /// The rows that are selected, an account's heading too.
    var selected: [HoldingsRow] {
        if let pointedAt { return [pointedAt] }
        return table.table.selectedRowIndexes.compactMap(table.row(atTableRow:))
    }

    var agentAnchors: [AgentAnchor] {
        if pointedAtChart || (isViewLoaded && holdsKeyboard(header)) {
            return model.chartAnchor.map { [$0] } ?? []
        }
        return selected.compactMap(\.anchor)
    }

    var agentFilters: JSONValue? { model.filters }

    func search(_ text: String) { model.search = text }

    private func holdsKeyboard(_ part: NSView) -> Bool {
        (view.window?.firstResponder as? NSView)?.isDescendant(of: part) == true
    }

    // MARK: State

    private struct State: Codable {
        var table: Data
        var open: Set<[HoldingsRow.ID]>
    }

    func saveState() -> Data? {
        try? JSONEncoder().encode(State(table: table.saveState(), open: table.openPaths))
    }

    func restoreState(_ data: Data) {
        guard let state = try? JSONDecoder().decode(State.self, from: data) else { return }
        table.openPaths.formUnion(state.open)
        table.restoreState(state.table)
        readColumns()
    }
}

/// The accounts and groups that the person closed, remembered on this Mac.
@MainActor private final class Folds {
    private let key: String
    private let defaults: UserDefaults
    private var folded: Set<String>

    init(key: String, defaults: UserDefaults) {
        self.key = key
        self.defaults = defaults
        folded = Set(defaults.stringArray(forKey: key) ?? [])
    }

    func contains(_ id: String) -> Bool { folded.contains(id) }

    func set(_ id: String, folded isFolded: Bool) {
        guard isFolded != folded.contains(id) else { return }
        if isFolded { folded.insert(id) } else { folded.remove(id) }
        defaults.set(folded.sorted(), forKey: key)
    }
}
