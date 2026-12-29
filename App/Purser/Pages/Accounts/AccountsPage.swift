import AppKit
import PurserKit
import SwiftUI

/// Every account in the sidebar's groups, with what feeds it, when it was last synced, and its
/// balance.
final class AccountsPage: NSViewController, Page, CommandChecking {
    private let context: PageContext
    var session: AppSession { context.session }
    let table: TableController<AccountLine>
    let filters = AccountsFilter()

    private var watch: Watch?
    private var notices: Watch?
    private var following: Task<Void, Never>?
    private var ageing: Task<Void, Never>?
    private let glow = RowGlow<ListedAccount>()
    /// Nil until the first answer of the present filter.
    private var accounts: [ListedAccount]?
    private var folds: AccountFolds
    private(set) var searched = ""
    /// The account to select once it is listed, after the page is brought back.
    var awaited: String?
    private lazy var filterButton = makeFilterButton()

    init(route: Route, context: PageContext) {
        self.context = context
        let session = context.session
        folds = AccountFolds(session.preferences)
        table = TableController(
            name: "accounts",
            columns: AccountsColumns(session: session) { [glow] in
                glow.state(of: $0.id)?.words(now: $0, session.values)
            }.all,
            children: { $0.isHeading ? $0.lines : nil }, defaults: session.preferences)
        super.init(nibName: nil, bundle: nil)
        setUpTable()
        glow.follow { [weak self] in self?.table.glow($0, isLit: $1) }
        filters.onChange = { [weak self] in self?.filterChanged() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    deinit {
        following?.cancel()
        ageing?.cancel()
    }

    // MARK: Page

    var pageTitle: String { "Accounts" }
    var pageSubtitle: String? { nil }
    var views: [PageView] { [] }
    var currentView: String?
    var toolbarCommands: [CommandID] { [.syncAllAccounts, .newAccount] }
    var toolbarFilter: NSView? { filterButton }
    var filterPanel: NSViewController? {
        AccountsFilterButton(filters: filters).filterPanel(session.values)
    }

    var agentAnchor: AgentAnchor? { agentAnchors.count == 1 ? agentAnchors[0] : nil }

    var agentAnchors: [AgentAnchor] {
        (pointedAt ?? table.selection.compactMap(\.account)).map {
            AgentAnchor(
                label: $0.summary.name,
                anchor: ["kind": "account", "account_id": .string($0.id)])
        }
    }

    /// The accounts whose menu is open, while one of its commands runs: a right-click on a row that
    /// is not selected is about that row.
    private var pointedAt: [ListedAccount]?

    /// The one selected account.
    var selected: ListedAccount? {
        let accounts = table.selection.compactMap(\.account)
        return accounts.count == 1 ? accounts[0] : nil
    }

    func search(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespaces)
        if text == searched { return }
        searched = text
        show()
    }

    // MARK: Views

    override func loadView() {
        let view = NSView()
        self.view = view
        addChild(table)
        let tokens = NSHostingView(
            rootView: AccountsTokens(filters: filters).environment(\.values, session.values))
        tokens.sizingOptions = [.intrinsicContentSize]
        self.tokens = tokens
        for part in [table.view, tokens] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            tokens.topAnchor.constraint(equalTo: safe.topAnchor),
            tokens.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            tokens.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            table.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            table.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            table.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        underTokens = table.view.topAnchor.constraint(equalTo: tokens.bottomAnchor)
        // Without tokens the table scrolls under the toolbar, as every table does.
        toTheTop = table.view.topAnchor.constraint(equalTo: view.topAnchor)
        placeTable()
    }

    private var tokens: NSView?
    private var underTokens: NSLayoutConstraint?
    private var toTheTop: NSLayoutConstraint?

    private func placeTable() {
        let hasTokens = !filters.filter.isEmpty
        // Or VoiceOver finds an empty group.
        tokens?.isHidden = !hasTokens
        (hasTokens ? toTheTop : underTokens)?.isActive = false
        (hasTokens ? underTokens : toTheTop)?.isActive = true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        read()
        notices = session.reads?.onChange { [weak self] in
            guard let self else { return }
            glow.expect($0, in: accounts ?? [])
        }
        following = Task { [weak self, session] in
            let changes = Observations { session.sync?.connections }
            for await _ in changes { self?.refreshCells() }
        }
        ageing = Task { [weak self] in
            while !Task.isCancelled {
                // "5 minutes ago" is another minute older.
                try? await Task.sleep(for: .seconds(60))
                self?.refreshCells()
            }
        }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        watch?.resume()
        notices?.resume()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if view.window?.firstResponder === view.window {
            view.window?.makeFirstResponder(table.table)
        }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        watch?.pause()
        notices?.pause()
    }

    private func makeFilterButton() -> NSView {
        NSHostingView(
            rootView: AccountsFilterButton(filters: filters).environment(\.values, session.values))
    }

    // MARK: The table

    private func setUpTable() {
        table.isGroup = { $0.isHeading }
        table.rowWords = (one: "account", many: "accounts")
        table.exportName = "Accounts"
        offerRows()
        table.table.setAccessibilityLabel("Accounts")
        table.errorWords = { ErrorWords($0).sentence }
        table.typeSelect = { $0.name }
        table.spoken = { [session, glow] line in
            guard let account = line.account else { return line.spokenHeading(session.values) }
            let words = account.spoken(
                session.values, lastSynced: session.sync?.lastSynced(account), now: .now)
            let change = glow.state(of: account.id)?.words(now: account, session.values)
            return [words, change].compactMap(\.self).joined(separator: ", ")
        }
        table.onOpen = { [weak self] line in
            guard let id = line.account?.id else { return }
            self?.open(id, inTab: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
        }
        table.onSelect = { [weak self] _ in
            self?.awaited = nil
            self?.context.navigator.pageChanged()
        }
        table.rowMenu = { [weak self] in self?.menu(for: $0) }
        NotificationCenter.default.addObserver(
            self, selector: #selector(folded), name: NSOutlineView.itemDidCollapseNotification,
            object: table.outline)
        NotificationCenter.default.addObserver(
            self, selector: #selector(unfolded), name: NSOutlineView.itemDidExpandNotification,
            object: table.outline)
    }

    @objc private func folded(_ notification: Notification) { note(notification, folded: true) }
    @objc private func unfolded(_ notification: Notification) { note(notification, folded: false) }

    /// What a search opens is not the person's doing.
    private func note(_ notification: Notification, folded: Bool) {
        guard !table.isApplying, searched.isEmpty,
            let node = notification.userInfo?["NSObject"] as? RowNode<AccountLine>,
            let line = node.row
        else { return }
        folds.set(line.id, folded: folded)
    }

    private func read() {
        watch?.cancel()
        accounts = nil
        glow.clear()
        watch = session.reads?.watchAccounts(
            hidden: filters.showsHidden, closed: filters.showsClosed
        ) { [weak self] in self?.take($0) }
    }

    private func take(_ answer: Result<[ListedAccount], PurserError>) {
        switch answer {
        case .success(let new):
            let old = accounts
            accounts = new
            show()
            // The first answer of a filter shows what is there, not what changed.
            if let old { glow.apply(old: old, new: new, notice: nil, differs: !=) }
        case .failure(let error):
            // What was read stays; a page without anything says why.
            guard accounts == nil else { return }
            table.setRows([])
            table.show(
                empty: ErrorWords(error).sentence,
                button: ("Try Again", { [weak self] in self?.session.reads?.refresh("/accounts") }))
        }
    }

    private func show() {
        guard let accounts else { return }
        var lines = AccountLine.list(accounts)
        let isEmpty = lines.isEmpty
        if !searched.isEmpty { lines = lines.compactMap { $0.matching(searched) } }
        for group in lines {
            open([group.id])
            for part in group.lines where part.isHeading { open([group.id, part.id]) }
        }
        table.setRows(lines)
        foldAgain(lines)
        if isEmpty { sayEmpty() } else { table.show(empty: "No account is called that.") }
        if let awaited, isShown(awaited, in: lines) {
            table.select(awaited, scroll: true)
            self.awaited = nil
        }
    }

    /// Closes what a search opened. The table itself only ever opens rows.
    private func foldAgain(_ lines: [AccountLine]) {
        guard searched.isEmpty else { return }
        table.applying {
            for line in lines + lines.flatMap(\.lines) where folds.folded.contains(line.id) {
                if let node = table.node(line.id) { table.outline?.collapseItem(node) }
            }
        }
    }

    /// Whether the heading at `path` is open, before the table shows it.
    private func open(_ path: [String]) {
        if searched.isEmpty, folds.folded.contains(path.last ?? "") {
            table.openPaths.remove(path)
        } else {
            table.openPaths.insert(path)
        }
    }

    /// Whether an account is listed under open headings only. Selecting it would open the others.
    private func isShown(_ id: String, in lines: [AccountLine]) -> Bool {
        lines.contains { line in
            line.id == id
                || !folds.folded.contains(line.id) && isShown(id, in: line.lines)
        }
    }

    private func sayEmpty() {
        let person = session.person
        let add: (() -> Void)? =
            person?.canWrite == true ? { [weak self] in self?.addAccount() } : nil
        let connect: (() -> Void)? =
            person?.isAdministrator == true ? { [weak self] in self?.showConnections() } : nil
        table.show(
            empty: "No accounts yet", button: add.map { ("New Account…", $0) },
            link: connect.map { ("Connect a Bank…", $0) })
    }

    private func addAccount() { commands.perform(.newAccount) }

    private func showConnections() {
        (NSApp.delegate as? AppDelegate)?.showSettings(pane: "connections")
    }

    private func refreshCells() { table.configureVisible { _ in true } }

    private func filterChanged() {
        guard isViewLoaded else { return }
        awaited = selected?.id
        placeTable()
        read()
        context.navigator.pageChanged()
    }

    // MARK: Commands

    private func open(_ id: String, inTab: Bool) {
        let route = Route.account(id, transaction: nil)
        if inTab { context.navigator.openInNewTab(route) } else { context.navigator.go(route) }
    }

    private var commands: AccountCommands {
        AccountCommands(
            session: session, window: view.window, route: .accounts, go: context.navigator.go)
    }

    /// The Account menu on the selected account.
    private var options: AccountOptionCommands { options(on: selected?.id) }

    private func options(on account: String?) -> AccountOptionCommands {
        AccountOptionCommands(session: session, window: view.window, account: account)
    }

    /// The selected account's bank, for Sync Now.
    private var target: AccountSync.Target? {
        selected.flatMap { AccountCommands.target($0.summary.connection, of: $0.id) }
    }

    func canPerform(_ command: CommandID) -> Bool {
        switch command {
        case .showHiddenAccounts, .showClosedAccounts: true
        case .syncNow: target.map(commands.canSync) ?? false
        default: options.canPerform(command)
        }
    }

    func isOn(_ command: CommandID) -> Bool {
        switch command {
        case .showHiddenAccounts: filters.showsHidden
        case .showClosedAccounts: filters.showsClosed
        default: false
        }
    }

    func commandTitle(_ command: CommandID) -> String? {
        command == .syncNow
            ? target.flatMap(commands.title) : options.commandTitle(command)
    }

    func commandStatus(_ command: CommandID) -> CommandStatus? {
        command == .syncNow ? target.map(commands.status) : nil
    }

    func perform(_ command: CommandID) {
        switch command {
        case .showHiddenAccounts: filters.toggle(AccountsFilter.hidden)
        case .showClosedAccounts: filters.toggle(AccountsFilter.closed)
        case .syncNow: if let target { commands.sync(target) }
        default: options.perform(command)
        }
    }

    // MARK: The row's menu

    private func menu(for lines: [AccountLine]) -> NSMenu? {
        let accounts = lines.compactMap(\.account)
        guard !accounts.isEmpty else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, enabled: Bool = true, _ act: @escaping () -> Void) {
            let item = MenuAction(title, act)
            item.isEnabled = enabled
            menu.addItem(item)
        }
        func addAgent() {
            let center = CommandCenter.shared
            for command in [CommandID.askAboutSelection, .haveAgentChange] {
                let window = view.window
                let title = center.title(of: command, from: window)
                add(title, enabled: center.canPerform(command, from: window)) { [weak self] in
                    self?.pointedAt = accounts
                    center.perform(command, from: window)
                    self?.pointedAt = nil
                }
            }
        }
        guard accounts.count == 1, let account = accounts.first else {
            addAgent()
            return menu
        }
        let route = Route.account(account.id, transaction: nil)
        add("Open") { [context] in context.navigator.go(route) }
        add("Open in New Tab") { [context] in context.navigator.openInNewTab(route) }
        add("Open in New Window") { [context] in context.navigator.openInNewWindow(route) }
        if let target = AccountCommands.target(account.summary.connection, of: account.id) {
            menu.addItem(.separator())
            let commands = commands
            add(commands.title(target) ?? "Sync Now", enabled: commands.canSync(target)) {
                commands.sync(target)
            }
            menu.items.last?.toolTip = commands.status(target).reason
        }
        let own = options(on: account.id).menuItems()
        if !own.isEmpty { menu.addItem(.separator()) }
        own.forEach(menu.addItem)
        menu.addItem(.separator())
        addAgent()
        return menu
    }
}

/// A menu item that does something of its own.
private final class MenuAction: NSMenuItem {
    private let act: () -> Void

    init(_ title: String, _ act: @escaping () -> Void) {
        self.act = act
        super.init(title: title, action: #selector(chosen), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not from a nib") }

    @objc private func chosen() { act() }
}
