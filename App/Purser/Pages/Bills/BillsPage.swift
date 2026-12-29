import AppKit
import PurserKit

/// Bills & income: every scheduled transaction under its accounts, with its occurrences.
final class BillsPage: NSViewController, Page {
    let context: PageContext
    let model: BillsModel
    let table: TableController<BillsRow>
    private let suggestions = NSButton(title: "", target: nil, action: nil)

    /// What the last command came to, in the status line until the next one.
    private var notice: String?
    var isDetecting = false

    /// The accounts that were listed so far: a new one starts open, and one that the person closed
    /// stays closed.
    var listed: Set<BillsRow.ID> = []
    /// Rows to select once they are listed.
    var awaited: Set<BillsRow.ID> = []
    /// A schedule that was just made, to select wherever it is listed.
    private var made: Schedule.ID?
    /// What the route asks for, until it is on screen.
    var landing: Landing?
    /// The ids of every line, to notice that an open row got other lines.
    private var shape: [BillsRow.ID] = []

    struct Landing {
        let schedule: Schedule.ID
        /// The ISO day of the occurrence to select under it.
        var occurrence: String?
        var edits = false
    }

    var session: AppSession { context.session }
    var values: Values { session.values }

    init(route: Route, context: PageContext) {
        self.context = context
        guard let client = context.session.client, let reads = context.session.reads else {
            fatalError("a page is only made while there is a server")
        }
        model = BillsModel(client: client, reads: reads, values: context.session.values)
        weak var page: BillsPage?
        table = TableController(
            name: "bills", columns: BillsColumns.make { page?.model.change(on: $0) },
            children: \.children, defaults: context.session.preferences)
        super.init(nibName: nil, bundle: nil)
        page = self
        switch route {
        case .schedule(let id, let day): landing = Landing(schedule: id, occurrence: day)
        case .editSchedule(let id): landing = Landing(schedule: id, edits: true)
        default: break
        }
        // It may be paused or ended, as on the web.
        if landing != nil { model.show(.all) }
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
        NotificationCenter.default.addObserver(
            self, selector: #selector(rowOpened),
            name: NSOutlineView.itemDidExpandNotification, object: table.outline)
        NotificationCenter.default.addObserver(
            self, selector: #selector(rowClosed),
            name: NSOutlineView.itemDidCollapseNotification, object: table.outline)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    private func setUpTable() {
        table.table.setAccessibilityLabel("Scheduled Transactions")
        table.exportName = "Bills & income"
        offerRows()
        // Below this the table scrolls sideways instead of cutting every name.
        table.table.tableColumn(withIdentifier: .init("name"))?.minWidth = 130
        table.table.tableColumn(withIdentifier: .init("repeats"))?.minWidth = 100
        table.rowWords = ("scheduled transaction", "scheduled transactions")
        table.isGroup = { if case .account = $0.kind { true } else { false } }
        table.spoken = { [weak self] row in
            [row.spoken, self?.model.change(on: row)].compactMap(\.self)
                .joined(separator: ", ")
        }
        table.typeSelect = \.cells.name
        table.errorWords = { ErrorWords($0).sentence }
        table.statusText = { [weak self] _ in self?.notice ?? "" }
        table.onSelect = { [weak self] _ in self?.say(nil) }
        table.rowMenu = { [weak self] rows in self?.menu(for: rows) }
        table.editors = { [weak self] in self?.overrideEditors($0) }
        table.onOpen = { [weak self] row in
            guard let self else { return }
            if canPerform(.editTransaction, on: row) {
                perform(.editTransaction, on: row)
            } else {
                NSSound.beep()
            }
        }
        table.onPreview = { [weak self] in self?.preview($0) }
    }

    override func loadView() {
        suggestions.isBordered = false
        suggestions.contentTintColor = .linkColor
        suggestions.setAccessibilityRole(.link)
        suggestions.setAccessibilityIdentifier("bills.suggestions")
        suggestions.target = self
        suggestions.action = #selector(goToSuggestions)
        suggestions.isHidden = true
        addChild(table)
        let row = NSStackView(views: [suggestions])
        row.edgeInsets = NSEdgeInsets(top: 7, left: 16, bottom: 7, right: 16)
        row.detachesHiddenViews = true
        let stack = NSStackView(views: [row, table.view])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        table.view.setContentHuggingPriority(.defaultLow, for: .vertical)
        let view = NSView()
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            table.view.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        self.view = view
        show()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        // A form needs the window.
        land()
    }

    @objc private func goToSuggestions() { context.navigator.go(.attention) }

    // MARK: Rows

    private func show() {
        guard isViewLoaded else { return }
        let words = values.suggestions(model.suggestions)
        suggestions.title = words ?? ""
        suggestions.isHidden = words == nil
        suggestions.superview?.isHidden = words == nil

        for row in model.rows where listed.insert(row.id).inserted {
            table.openPaths.insert([row.id])
        }
        table.setRows(model.rows)
        // The table looks for new lines under its top rows only, and an occurrence is deeper.
        var ids: [BillsRow.ID] = []
        func add(_ rows: [BillsRow]) {
            for row in rows {
                ids.append(row.id)
                add(row.children ?? [])
            }
        }
        add(model.rows)
        if ids != shape {
            shape = ids
            table.change { _ in .structure }
        }
        if let empty = model.emptyWords {
            if model.hasRead {
                table.show(empty: empty)
            } else {
                table.show(
                    empty: empty,
                    button: ("Try Again", { [weak self] in self?.model.tryAgain() }))
            }
        } else {
            table.show(empty: "")
        }
        selectAwaited()
        land()
    }

    /// Under its own account first: a transfer is also under the other one.
    private func row(of schedule: Schedule.ID) -> BillsRow? {
        let rows = model.rows.flatMap { $0.children ?? [] }.filter {
            $0.schedule?.schedule.id == schedule
        }
        return rows.first { $0.schedule?.isOtherSide == false } ?? rows.first
    }

    /// Goes where the route leads, once: a list that is read again later moves nothing.
    private func land() {
        guard let landing, model.hasRead else { return }
        guard let row = row(of: landing.schedule) else {
            // The accounts it is listed under may still be on their way.
            if model.hasEverything { self.landing = nil }
            return
        }
        if landing.edits {
            guard view.window != nil, session.today != nil else { return }
            self.landing = nil
            table.select(row.id, scroll: true)
            if canPerform(.editTransaction, on: row) { perform(.editTransaction, on: row) }
        } else if let day = landing.occurrence {
            guard !isOpen(row) else {
                let lines = (row.children ?? []).flatMap { [$0] + ($0.children ?? []) }
                if let line = lines.first(where: { $0.occurrence?.slot?.iso == day }) {
                    self.landing = nil
                    table.select(line.id, scroll: true)
                } else if model.hasOccurrences(of: landing.schedule) {
                    self.landing = nil
                }
                return
            }
            table.select(row.id, scroll: true)
            if !isOpen(row) { toggle(row) }
        } else {
            self.landing = nil
            table.select(row.id, scroll: true)
        }
    }

    private func selectAwaited() {
        if let made {
            if let found = row(of: made) {
                self.made = nil
                table.select(found.id, scroll: true)
                // Return and the arrows are about the new row, unless the person types by now.
                if let window = view.window, !(window.firstResponder is NSText) {
                    window.makeFirstResponder(table.table)
                }
            }
        }
        guard !awaited.isEmpty else { return }
        for id in awaited {
            guard let node = table.node(id), let line = table.tableRow(of: node) else { continue }
            awaited.remove(id)
            table.table.selectRowIndexes([line], byExtendingSelection: true)
        }
    }

    private func scheduleRow(in notification: Notification) -> BillsRow? {
        let node = notification.userInfo?["NSObject"] as? RowNode<BillsRow>
        guard let row = node?.row, case .schedule = row.kind else { return nil }
        return row
    }

    @objc private func rowOpened(_ notification: Notification) {
        guard let id = scheduleRow(in: notification)?.schedule?.schedule.id else { return }
        // After the outline has opened it: the answer can be here already, and changes the lines.
        Task { [model] in model.open(id) }
    }

    @objc private func rowClosed(_ notification: Notification) {
        guard let row = scheduleRow(in: notification), let id = row.schedule?.schedule.id
        else { return }
        Task { [weak self] in
            guard let self, !isOpen(row) else { return }
            // A transfer is in two lists, and the other row may still be open.
            let others = model.rows.flatMap { $0.children ?? [] }.filter {
                $0.schedule?.schedule.id == id && $0.id != row.id
            }
            if !others.contains(where: isOpen) { model.close(id) }
        }
    }

    func isOpen(_ row: BillsRow) -> Bool {
        table.openPaths.contains([row.accountID, row.id])
    }

    func toggle(_ row: BillsRow) {
        guard let node = table.node(row.id), let outline = table.outline else { return }
        outline.isItemExpanded(node) ? outline.collapseItem(node) : outline.expandItem(node)
    }

    /// What a command came to, in the status line and for VoiceOver.
    func say(_ words: String?) {
        guard words != notice else { return }
        notice = words
        table.refreshStatus()
        guard let words else { return }
        NSAccessibility.post(
            element: view.window ?? view as Any, notification: .announcementRequested,
            userInfo: [
                .announcement: words, .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ])
    }

    func select(made id: Schedule.ID) {
        made = id
        selectAwaited()
    }

    /// The one row that commands are about, an account's heading too.
    var current: BillsRow? {
        let lines = table.table.selectedRowIndexes
        return lines.count == 1 ? lines.first.flatMap(table.row(atTableRow:)) : nil
    }

    // MARK: The window

    var pageTitle: String { session.title(of: .bills) }
    var pageSubtitle: String? { nil }

    var views: [PageView] {
        ScheduleStatus.allCases.map { PageView(id: $0.rawValue, title: $0.label) }
    }

    var currentView: String? {
        get { model.status.rawValue }
        set {
            guard let status = newValue.flatMap(ScheduleStatus.init) else { return }
            say(nil)
            model.show(status)
        }
    }

    var toolbarCommands: [CommandID] { [.detectSchedules, .newSchedule] }

    var agentAnchor: AgentAnchor? {
        guard let row = current, let schedule = row.schedule else { return nil }
        let name = ScheduleWords(schedule, names: model.names, values: values).name
        var anchor: [String: JSONValue] = [
            "kind": "schedule_item", "schedule_id": .string(schedule.schedule.id),
        ]
        guard let occurrence = row.occurrence else {
            return AgentAnchor(label: "Scheduled item · \(name)", anchor: .object(anchor))
        }
        if let slot = occurrence.slot { anchor["occurrence_date"] = .string(slot.iso) }
        return AgentAnchor(
            label: "Scheduled item · \(name) · \(values.day(occurrence.date))",
            anchor: .object(anchor))
    }

    func search(_ text: String) { model.search = text.trimmingCharacters(in: .whitespaces) }
}

/// The table's columns. Every word is the row's own.
@MainActor private enum BillsColumns {
    static func make(change: @escaping (BillsRow) -> String?) -> [TableColumn<BillsRow>] {
        let name = TableColumn<BillsRow>("name", "Payee or account") { row in
            var isQuiet = false
            if case .note = row.kind { isQuiet = true }
            let more = [row.cells.detail, change(row)].compactMap(\.self)
            return CellContent(
                row.cells.name, secondary: more.isEmpty ? nil : more.joined(separator: " · "),
                color: isQuiet ? .secondaryLabelColor : nil, help: change(row))
        }
        // Of a set width: names and repeat rules share what is left.
        var category = TableColumn<BillsRow>("category", "Category", kind: .custom) { row in
            CellContent(
                row.cells.category, color: isCount(row) ? .secondaryLabelColor : nil)
        }
        category.width = 130
        let repeats = TableColumn<BillsRow>("repeats", "Repeats") { CellContent($0.cells.repeats) }
        var amount = TableColumn<BillsRow>("amount", "Amount", kind: .amount) { row in
            CellContent(
                row.cells.amount, color: color(row), copyText: row.money?.string,
                help: row.cells.amountHelp)
        }
        amount.width = 102
        var nextDue = TableColumn<BillsRow>("due", "Next due", kind: .date) { row in
            CellContent(
                row.cells.nextDue,
                copyText: row.cells.nextDue.isEmpty ? nil : row.schedule?.schedule.nextDue?.iso)
        }
        nextDue.width = 94
        var status = TableColumn<BillsRow>("status", "Status", kind: .custom) { row in
            CellContent(
                row.cells.status, color: row.occurrence?.isOverdue == true ? .readableRed : nil)
        }
        status.width = 64
        return [name, category, repeats, amount, nextDue, status]
    }

    /// Whether the category column says how many lines are under this one.
    private static func isCount(_ row: BillsRow) -> Bool {
        switch row.kind {
        case .account, .matched: true
        default: false
        }
    }

    private static func color(_ row: BillsRow) -> NSColor? {
        guard let money = row.money else { return .secondaryLabelColor }
        return money.isNegative ? .readableRed : nil
    }
}
