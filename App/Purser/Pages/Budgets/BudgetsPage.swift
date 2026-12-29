import AppKit
import PurserKit
import SwiftUI

/// Budgets: a budget's amounts against what was spent and received in a month or a year. The
/// amounts are changed in their cells.
final class BudgetsPage: NSViewController, Page {
    let context: PageContext
    let model: BudgetsModel
    let table: TableController<BudgetRow>
    let layout = BudgetsLayout()
    private var headerHeight: NSLayoutConstraint?
    private var empty: NSView?
    private var toolbarView: NSView?
    private var following: Task<Void, Never>?

    /// Every row that could be open so far: a new one starts open, and one that the person closed
    /// stays closed.
    var listed: Set<[BudgetRow.ID]> = []
    /// Every row, to notice that one under another came or went.
    private var shape: [[BudgetRow.ID]] = []
    var selected: BudgetRow.ID?
    /// The row whose amount is being changed.
    var editing: BudgetRow.ID?
    /// The one Tab goes to once this is saved.
    var next: BudgetRow.ID?

    var session: AppSession { context.session }
    var values: Values { session.values }

    init(route: Route, context: PageContext) {
        self.context = context
        guard let client = context.session.client, let reads = context.session.reads else {
            fatalError("a page is only made while there is a server")
        }
        var link = BudgetLink()
        if case .budget(let given) = route { link = given }
        model = BudgetsModel(
            client: client, reads: reads, values: context.session.values,
            today: context.session.today, link: link)
        weak var page: BudgetsPage?
        table = TableController(
            name: "budgets",
            columns: BudgetsColumns.make(values: context.session.values) {
                page?.model.change(on: $0)
            },
            children: \.children, defaults: context.session.preferences)
        super.init(nibName: nil, bundle: nil)
        page = self
        setUpTable()
        model.onChange = { [weak self] in self?.show() }
        model.onGlow = { [weak self] rows, isLit in
            guard let table = self?.table else { return }
            // Once it fades, what changed goes from the name too.
            if isLit {
                table.glow(rows)
            } else {
                table.configureVisible { $0.row.map { rows.contains($0.id) } ?? false }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit { following?.cancel() }

    private func setUpTable() {
        table.exportName = "Budgets"
        offerRows()
        table.rowWords = ("line", "lines")
        table.table.setAccessibilityLabel("Budget Lines")
        BudgetsColumns.explain(table.table)
        table.isGroup = { $0.kind == .section }
        table.isTotal = { $0.kind == .total }
        table.spoken = { [weak self, values] row in
            [row.spoken(values), self?.model.change(on: row)].compactMap(\.self)
                .joined(separator: ", ")
        }
        table.typeSelect = \.name
        table.errorWords = { ErrorWords($0).sentence }
        table.statusText = { [weak self, values] _ in
            guard let self, model.isCurrent else { return "" }
            return model.status?.adjustmentWords(values) ?? ""
        }
        table.rowMenu = { [weak self] in self?.menu(for: $0) }
        table.editors = { [weak self] in self?.editors(for: $0) }
    }

    // MARK: Views

    override func loadView() {
        let view = NSView()
        self.view = view
        addChild(table)
        let header = NSHostingView(
            rootView: BudgetsHeader(
                model: model, layout: layout, session: session,
                actions: BudgetsHeader.Actions(
                    openCategory: { [weak self] in self?.select(category: $0) },
                    heightChanged: { [weak self] in self?.headerHeight?.constant = $0 },
                    controls: { [weak self, model, values] in
                        self?.controls ?? BudgetsToolbar(model: model, values: values)
                    })))
        // The view's own size would be the one of a header as wide as it likes, with every line
        // unbroken; in a narrow window some of them wrap.
        header.sizingOptions = []
        header.setAccessibilityLabel("Figures and Chart")
        let edge = NSBox()
        edge.boxType = .separator
        let height = header.heightAnchor.constraint(equalToConstant: 80)
        headerHeight = height
        for part in [header, edge, table.view] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        NSLayoutConstraint.activate([
            height,
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            edge.topAnchor.constraint(equalTo: header.bottomAnchor),
            edge.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            edge.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            table.view.topAnchor.constraint(equalTo: edge.bottomAnchor),
            table.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            table.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            table.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        show()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        following = Task { [weak self, session] in
            for await today in Observations({ session.today }) {
                self?.model.update(today: today)
            }
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard layout.roomChanged(view.safeAreaRect.size, budget: model.budget) else { return }
        // The toolbar lays the window out again, which this must not do while it is laid out.
        Task { [context] in context.navigator.pageChanged() }
    }

    private func show() {
        guard isViewLoaded else { return }
        showEmpty()
        // A window that was not laid out yet says nothing about its room.
        if view.safeAreaRect.width > 0 {
            _ = layout.roomChanged(view.safeAreaRect.size, budget: model.budget)
        }
        // The figures of the period before would pass for this one's.
        let rows = model.isCurrent ? model.rows : []
        var paths: [[BudgetRow.ID]] = []
        func add(_ rows: [BudgetRow], under parent: [BudgetRow.ID]) {
            for row in rows {
                let path = parent + [row.id]
                paths.append(path)
                guard let children = row.children else { continue }
                if listed.insert(path).inserted { table.openPaths.insert(path) }
                add(children, under: path)
            }
        }
        add(rows, under: [])
        table.countedRows = model.isCurrent ? model.lines.count : 0
        table.setRows(rows)
        // The table looks for new lines under its top rows only.
        if paths != shape {
            shape = paths
            table.change { _ in .structure }
        }
        table.show(empty: model.isCurrent && rows.isEmpty ? BudgetWords.noLines : "")
        table.refreshStatus()
        if let id = selected, table.node(id) != nil {
            selected = nil
            table.select(id, scroll: true)
        }
        context.navigator.pageChanged()
    }

    /// In place of everything else: there is no budget yet, or none could be read.
    private func showEmpty() {
        let isEmpty = model.budgets != nil && model.budget == nil
        let isShown = isEmpty || (model.budgets == nil && model.problem != nil)
        guard isShown != (empty != nil) else { return }
        for part in view.subviews where part !== empty { part.isHidden = isShown }
        empty?.removeFromSuperview()
        empty = nil
        guard isShown else { return }
        let content = NSHostingView(
            rootView: NoBudgetsView(
                model: model, newBudget: { [weak self] in self?.perform(.newBudget) },
                canWrite: canWrite))
        content.sizingOptions = []
        content.frame = view.bounds
        content.autoresizingMask = [.width, .height]
        view.addSubview(content)
        empty = content
    }

    /// The one selected row.
    var current: BudgetRow? {
        let lines = table.table.selectedRowIndexes
        return lines.count == 1 ? lines.first.flatMap(table.row(atTableRow:)) : nil
    }

    private func select(category: String) {
        guard let row = model.lines.first(where: { $0.line?.category == category }) else { return }
        table.select(row.id, scroll: true)
        view.window?.makeFirstResponder(table.table)
    }

    // MARK: The window

    var pageTitle: String { session.title(of: .budgets) }

    var pageSubtitle: String? {
        guard let budget = model.budget else { return nil }
        let start = "Started \(values.month(budget.startsOn))"
        return [start, budget.notes].compactMap(\.self).filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    var views: [PageView] {
        model.budget == nil
            ? [] : BudgetView.Mode.allCases.map { PageView(id: $0.rawValue, title: $0.label) }
    }

    var currentView: String? {
        get { model.mode.rawValue }
        set { if let mode = newValue.flatMap(BudgetView.Mode.init) { model.show(mode) } }
    }

    var toolbarCommands: [CommandID] { model.budget == nil ? [] : [.newBudgetLine] }

    /// Which budget and which period: the page's own controls.
    var toolbarFilter: NSView? {
        guard model.budget != nil, !layout.isNarrow else { return nil }
        if let toolbarView { return toolbarView }
        let content = NSHostingView(rootView: controls)
        content.sizingOptions = [.intrinsicContentSize]
        toolbarView = content
        return content
    }

    var filterPanel: NSViewController? {
        toolbarFilter.map { _ in controls.filterPanel(values, isButton: false) }
    }

    var filterMenu: [NSMenuItem] { toolbarFilter == nil ? [] : controls.menuItems }

    private var controls: BudgetsToolbar {
        BudgetsToolbar(
            model: model, values: values,
            canPerform: { [weak self] in self?.canPerform($0) ?? false },
            reason: { [weak self] in self?.commandStatus($0)?.reason },
            perform: { [weak self] in self?.perform($0) })
    }

    var agentFilters: JSONValue? {
        guard let budget = model.budget, let view = model.view else { return nil }
        return [
            "period": .string(view.period), "budget_id": .string(budget.id), "show_archived": true,
        ]
    }

    var agentAnchor: AgentAnchor? {
        guard let budget = model.budget, let view = model.view, let row = current,
            let line = row.line
        else { return nil }
        return AgentAnchor(
            label: "Budget line · \(row.name) · \(view.period)",
            anchor: [
                "kind": "budget_line", "budget_id": .string(budget.id),
                "category": .string(line.category), "period": .string(view.period),
            ])
    }

    func search(_ text: String) {}

    var showsChart: Bool {
        get { layout.showsChart }
        set {
            layout.showsChart = newValue
            context.navigator.pageChanged()
        }
    }

    var hasChart: Bool { model.isCurrent && !model.lines.isEmpty }
}
