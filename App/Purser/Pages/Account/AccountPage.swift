import AppKit
import PurserKit
import SwiftUI
import os

/// An account: its balances and chart above one continuous register.
///
/// The model reads; this puts what it read into the table and takes what the person does back.
/// Its commands are in `AccountPage+Commands.swift`, its rows in `AccountPage+Register.swift`.
final class AccountPage: NSViewController, Page {
    let id: String
    let context: PageContext
    let model: AccountPageModel?
    let layout = AccountPageLayout()
    let table: TableController<RegisterItem>
    var session: AppSession { context.session }

    /// Commands another part of the app adds, and the views of a brokerage account.
    private(set) lazy var actions = AccountSlots.actions?(self)
    /// What a loan or a property shows above the register.
    private(set) var panel: AccountPanel?
    var editing: AccountEditing? { actions as? AccountEditing }
    /// The rows of the menu that is open, for the agent: they need not be the selected ones.
    var pointedAt: [RegisterItem]?
    /// What to do with a row that a link leads to, once it is there and selected.
    var awaited: (row: String, act: (RegisterItem) -> Void)?
    /// What a brokerage account's own views share.
    private(set) lazy var investmentChoices = InvestmentChoices(preferences: session.preferences)
    private(set) var ownViews: [(view: PageView, content: any InvestmentView)] = []
    /// The view of `ownViews` that is in front, or nil for the register.
    private(set) var ownView: String?
    /// A brokerage account opens on its first own view, unless a link leads into its register or
    /// the window remembers another one.
    var opensOnRegister = false
    var rememberedView: String?
    var rememberedStates: [String: Data] = [:]
    private var searched = ""

    private let header = NSView()
    private var headerHeight: NSLayoutConstraint?
    /// What a long header leaves the register.
    private var registerRoom: NSLayoutConstraint?
    private var following: Task<Void, Never>?
    private var ageing: Task<Void, Never>?
    private lazy var filterButton = makeFilterButton()
    /// Written anew each minute: "synced 5 minutes ago".
    private var now = Date.now
    /// What the rows are written with, from the first of them on.
    var writing: RegisterWriting?
    /// `selectedRows` of the selection that was gathered last.
    var keptRows: (selection: Int, rows: [RegisterItem])?
    /// From asking for another list until its first rows are here.
    var waiting: OSSignpostIntervalState?

    init(route: Route, context: PageContext) {
        let id = route.account ?? ""
        var (transaction, filters, forecast) = (String?.none, RegisterFilters(), Int?.none)
        switch route {
        case .account(_, let row):
            transaction = row
            opensOnRegister = row != nil
        case .register(_, let asked, let days):
            (filters, forecast) = (asked, days)
            opensOnRegister = true
        default: break
        }
        self.id = id
        self.context = context
        model = AccountPageModel(
            account: id, transaction: transaction, filters: filters, forecast: forecast,
            session: context.session)
        let mark = Relay<RegisterItem>()
        let shown = AccountTableState()
        self.shown = shown
        table = TableController(
            name: "register.\(id)",
            columns: RegisterColumns.make(
                showsBalances: { shown.showsBalances }, showsMemos: { shown.showsMemos },
                chip: { shown.chip?($0) }, change: { shown.change?($0) },
                onMark: { mark.action?($0) })
                + [
                    AgentPin.column(session: context.session) {
                        $1.line == nil ? $0.agent.pins.thread(ofTransaction: $1.row.id) : nil
                    } label: {
                        $0.words.name
                    }
                ],
            children: { $0.lines }, defaults: context.session.preferences)
        super.init(nibName: nil, bundle: nil)
        mark.action = { [weak self] in self?.toggleMark(of: [$0]) }
        setUpTable()
    }

    /// What the columns ask for while they draw.
    let shown: AccountTableState

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    deinit {
        following?.cancel()
        ageing?.cancel()
    }

    // MARK: Page

    var pageTitle: String {
        model?.account?.name ?? session.title(of: .account(id, transaction: nil))
    }

    var pageSubtitle: String? {
        guard let model, let account = model.account else { return nil }
        let facts = account.heading(values: session.values, lastSync: model.bankSync, now: now)
        return (facts + [model.accountChange?.title].compactMap(\.self)).joined(separator: " · ")
    }

    var views: [PageView] {
        ownViews.map(\.view)
            + RegisterView.allCases.map { view in
                let count = view == .notCleared ? model?.account?.figures?.notClearedCount ?? 0 : 0
                return PageView(
                    id: view.rawValue,
                    title: count > 0 ? "\(view.title) (\(count.formatted()))" : view.title)
            }
    }

    var currentView: String? {
        get { ownView ?? model?.filters.view.rawValue }
        set {
            ownView = ownViews.contains { $0.view.id == newValue } ? newValue : nil
            showOwnView()
            shownOwnView?.search(searched)
            if let view = newValue.flatMap(RegisterView.init) { model?.filters.view = view }
        }
    }

    /// The investments in front of the register.
    var shownOwnView: (any InvestmentView)? {
        ownView.flatMap { id in ownViews.first { $0.view.id == id }?.content }
    }

    var toolbarCommands: [CommandID] { shownOwnView?.toolbarCommands ?? [] }
    var agentFilters: JSONValue? { shownOwnView?.agentFilters }
    var toolbarFilter: NSView? {
        ownView == nil ? filterButton : shownOwnView?.toolbarFilter
    }
    var filterPanel: NSViewController? {
        guard ownView == nil else {
            return shownOwnView?.filterChoice?.filterPanel(session.values, isButton: false)
        }
        guard let model else { return nil }
        return AccountFilterButton(model: model, session: session).filterPanel(session.values)
    }

    var filterMenu: [NSMenuItem] { shownOwnView?.filterMenu ?? [] }

    /// What a question is about: the one selected row, or the account.
    var agentAnchor: AgentAnchor? {
        if let own = shownOwnView?.agentAnchors, own.count == 1 { return own[0] }
        return askedAbout.count == 1
            ? agentAnchors.first
            : AgentAnchor(
                label: pageTitle, anchor: ["kind": "account", "account_id": .string(id)])
    }

    private var askedAbout: [RegisterItem] {
        shownOwnView == nil ? pointedAt ?? selectedRows : []
    }

    var agentAnchors: [AgentAnchor] {
        if let own = shownOwnView?.agentAnchors, !own.isEmpty { return own }
        guard !askedAbout.isEmpty else { return agentAnchor.map { [$0] } ?? [] }
        return askedAbout.map { row in
            AgentAnchor(
                label: row.words.name,
                anchor: [
                    "kind": "transaction", "transaction_id": .string(row.row.id),
                    "account_id": .string(id),
                ])
        }
    }

    func search(_ text: String) {
        searched = text
        if let shownOwnView { shownOwnView.search(text) } else { model?.search(text) }
    }

    var searchMenu: NSMenu? { Self.searchHelp }

    /// How to search, in the menu under the field's magnifying glass. An example is put in the
    /// field when it is chosen.
    static let searchHelp: NSMenu = {
        let menu = NSMenu()
        menu.addItem(.sectionHeader(title: RegisterFilters.searchLead))
        for (example, meaning) in RegisterFilters.searchExamples {
            let item = NSMenuItem(
                title: example, action: #selector(SearchExamples.choose), keyEquivalent: "")
            item.subtitle = meaning
            item.target = SearchExamples.shared
            menu.addItem(item)
        }
        return menu
    }()

    // MARK: Views

    override func loadView() {
        let view = NSView()
        self.view = view
        addChild(table)
        for part in [header, table.view] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            table.view.topAnchor.constraint(equalTo: header.bottomAnchor),
            table.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            table.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            table.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        registerRoom = table.view.heightAnchor.constraint(greaterThanOrEqualToConstant: 180)
        fillHeader()
    }

    private func fillHeader() {
        guard let model else { return }
        let panel = AccountSlots.panel?(self)
        self.panel = panel
        let content = NSHostingView(
            rootView: AccountHeader(
                model: model, layout: layout, session: session, notes: editing?.notes,
                actions: AccountHeader.Actions(
                    openDay: { [weak self] in self?.open($0) },
                    showEstimates: { [weak self] in self?.showEstimates() },
                    keep: { [weak self] in self?.keep($0) },
                    go: { [weak self] in self?.context.navigator.go($0) },
                    panel: panel,
                    heightChanged: { [weak self] in self?.headerHeight?.constant = $0 })))
        // The view's own size would be the one of a header as wide as it likes, with every line
        // unbroken; in a narrow window some of them wrap.
        content.sizingOptions = []
        let height = content.heightAnchor.constraint(equalToConstant: 80)
        // It gives way to the register's room, and never makes the window larger.
        height.priority = .dragThatCannotResizeWindow
        headerHeight = height
        // VoiceOver stops at the group before what is in it.
        content.setAccessibilityLabel("Balances and Chart")
        content.translatesAutoresizingMaskIntoConstraints = false
        let edge = NSBox()
        edge.boxType = .separator
        edge.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(content)
        header.addSubview(edge)
        NSLayoutConstraint.activate([
            height,
            content.topAnchor.constraint(equalTo: header.topAnchor),
            content.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            edge.topAnchor.constraint(equalTo: content.bottomAnchor),
            edge.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            edge.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            edge.bottomAnchor.constraint(equalTo: header.bottomAnchor),
        ])
    }

    private func makeFilterButton() -> NSView? {
        guard let model else { return nil }
        let button = NSHostingView(rootView: AccountFilterButton(model: model, session: session))
        button.sizingOptions = [.intrinsicContentSize]
        return button
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        guard let model else { return }
        takeOrder()
        connectModel()
        // It follows the model from the start: recommendations and the agent's signs.
        _ = actions
        model.start()
        makeOwnViews()
        follow()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        Timing.untilDrawn("Page", sinceEvent: true)
        if let window = view.window { layout.showsChart = ChartFolds.shows(in: window, layout) }
        model?.resume()
        ageing = Task { [weak self] in
            while !Task.isCancelled {
                self?.now = .now
                self?.context.navigator.pageChanged()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        ageing?.cancel()
        model?.pause()
        // What the last reconcile did is said once.
        AccountFacts.of(session).say(nil, of: id)
    }

    /// The window's title, its views and the empty table's words follow the model.
    private func follow() {
        struct Seen: Equatable, Sendable {
            let account: RegisterAccount?
            let change: AccountChange?
            let sync: AppSession.BankSync
            let filters: RegisterFilters
            let problems: [ErrorWords?]
            let total: Int?
            let suggestion: String?
        }
        following = Task { [weak self, model] in
            for await _ in Observations({
                Seen(
                    account: model?.account, change: model?.accountChange,
                    sync: model?.bankSync ?? .none,
                    filters: model?.filters ?? RegisterFilters(),
                    problems: [model?.problem, model?.listProblem], total: model?.total,
                    suggestion: model?.didYouMean)
            }) {
                guard let self else { return }
                makeOwnViews()
                registerRoom?.isActive = AccountPageLayout.isLong(model?.account?.type)
                explainEmpty()
                context.navigator.pageChanged()
            }
        }
    }

    /// Makes a brokerage account's own views once it is read, and shows the one it opens on.
    private func makeOwnViews() {
        guard ownViews.isEmpty, model?.account?.type == "brokerage" else { return }
        ownViews = AccountSlots.brokerage?(self) ?? []
        for (view, content) in ownViews {
            if let state = rememberedStates[view.id] { content.restoreState(state) }
        }
        guard !opensOnRegister else { return }
        let opened = ownViews.first { $0.view.id == rememberedView } ?? ownViews.first
        rememberedView = nil
        currentView = opened?.view.id
    }

    /// Puts a brokerage account's own view in front of the register, or takes it away.
    private func showOwnView() {
        for (view, content) in ownViews {
            let isShown = view.id == ownView
            if isShown, content.parent == nil {
                addChild(content)
                content.view.frame = self.view.bounds
                content.view.autoresizingMask = [.width, .height]
                self.view.addSubview(content.view)
            }
            content.viewIfLoaded?.isHidden = !isShown
        }
        header.isHidden = ownView != nil
        table.view.isHidden = ownView != nil
    }
}

/// What the register's columns ask for while they draw.
@MainActor final class AccountTableState {
    var showsBalances = true
    var showsMemos = false
    var chip: ((RegisterItem) -> NSView?)?
    /// What a row that glows said before, and the agent that changed it.
    var change: ((RegisterItem) -> String?)?
}

/// An action that is only known once the page is there.
@MainActor private final class Relay<Value> {
    var action: ((Value) -> Void)?
}

/// Whether a window shows balance charts: every account opened in it does the same.
@MainActor enum ChartFolds {
    private static let folds = NSMapTable<NSWindow, NSNumber>.weakToStrongObjects()

    /// What the window remembers, or what the page was brought back with.
    static func shows(in window: NSWindow, _ layout: AccountPageLayout) -> Bool {
        if let shows = folds.object(forKey: window) { return shows.boolValue }
        set(layout.showsChart, in: window)
        return layout.showsChart
    }

    static func set(_ shows: Bool, in window: NSWindow) {
        folds.setObject(NSNumber(value: shows), forKey: window)
    }
}

/// Puts a search example in the field of the window in front.
@MainActor private final class SearchExamples: NSObject {
    static let shared = SearchExamples()

    @objc func choose(_ item: NSMenuItem) {
        guard let window = NSApp.mainWindow?.windowController as? MainWindowController else {
            return
        }
        window.search(for: item.title)
    }
}
