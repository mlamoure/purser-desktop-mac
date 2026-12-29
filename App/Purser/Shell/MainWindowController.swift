import AppKit
import PurserKit

/// One main window: the sidebar, a page with a way back, and the agent's pane.
final class MainWindowController: NSWindowController, NSWindowDelegate {
    static let identifier = NSUserInterfaceItemIdentifier("main")
    static let minimumSize = NSSize(width: 900, height: 560)
    static let defaultSize = NSSize(width: 1200, height: 760)

    /// A place in the window's history. The nearest ones keep their page; the others what it
    /// saved.
    @MainActor final class Visit {
        let route: Route
        var page: (any Page)?
        var saved: Data?
        /// What the search field held. It stays in memory: it is not for the disk.
        var search = ""
        /// The account a search of every account came from.
        var scope: Route?

        init(_ route: Route, saved: Data? = nil) {
            self.route = route
            self.saved = saved
            search = route.search
        }

        init(_ place: WindowState.Place) {
            route = place.route
            saved = place.page
            search = place.route.search
        }

        var place: WindowState.Place {
            // A page that has not read what it shows has nothing to say yet.
            WindowState.Place(
                route: route.restorable, page: page.flatMap { $0.saveState() } ?? saved)
        }
    }

    let session: AppSession
    let split: MainSplitController
    let toolbar = MainToolbar()
    /// Nil where something else stands in for it.
    let agentPane: AgentPane?
    private unowned let windows: MainWindows
    private let makePage: @MainActor (Route, PageContext) -> any Page
    private let sidebar: SidebarController
    /// Prints and exports what the window shows.
    let reports = ReportDesk()
    let content: ContentController
    private let foot = SidebarFoot()
    let inertBar = InertBar()
    let scopeBar = SearchScopeBar()
    var goToPanel: GoToPanel?
    private(set) var history: History<Visit>
    private var stage: AppSession.Stage?
    /// The page to start on, until the account it names is read.
    private var start: StartPage?
    private var following: Task<Void, Never>?

    init(
        session: AppSession, windows: MainWindows, state: WindowState, start: StartPage? = nil,
        makePage: @escaping @MainActor (Route, PageContext) -> any Page = PageRegistry.make
    ) {
        self.session = session
        self.windows = windows
        self.start = start
        self.makePage = makePage
        history = History(Visit(state.place))
        sidebar = SidebarController(session: session)
        content = ContentController(reportLine: reports.line)
        let navigator = WindowNavigator()
        let context = PageContext(session: session, navigator: navigator)
        let agent =
            AgentPaneRegistry.make?(context) { [weak navigator] in navigator?.window?.page }
            ?? AgentPanePlaceholder()
        agentPane = agent as? AgentPane
        split = MainSplitController(
            sidebar: sidebar, foot: foot, content: content, top: [inertBar, scopeBar], agent: agent)
        let window = MainWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: true)
        super.init(window: window)
        navigator.window = self
        window.contentViewController = split
        window.setContentSize(Self.defaultSize)
        window.identifier = Self.identifier
        window.tabbingIdentifier = Self.identifier.rawValue
        window.isReleasedWhenClosed = false
        window.isRestorable = true
        window.restorationClass = MainWindows.self
        window.delegate = self
        window.registerForDraggedTypes([.fileURL])
        window.toolbar = toolbar.make(for: self)
        window.toolbarStyle = .unified
        window.minSize = Self.minimumSize
        // AppKit adds what the toolbar is taller than a title bar.
        let added = window.minSize.height - Self.minimumSize.height
        window.minSize.height = Self.minimumSize.height - added

        sidebar.onSelect = { [weak self] in self?.go($0) }
        sidebar.onOpen = { [weak self] route, inTab in
            guard let self else { return }
            self.windows.open(route, beside: self, inTab: inTab)
        }
        sidebar.options = { [weak self] in
            AccountOptionCommands(session: session, window: self?.window, account: $0).menuItems()
        }
        reports.onEnd = { [weak self] in self?.pageChanged() }
        sidebar.onChange = { [weak self] in self?.window?.invalidateRestorableState() }
        sidebar.onModel = { [foot] in foot.show($0) }
        inertBar.show(session.isInert)
        scopeBar.onChoose = { [weak self] in self?.search(everyAccount: $0) }
        split.onChange = { [weak self] in
            self?.window?.invalidateRestorableState()
            self?.agentPane?.windowChanged()
        }
        AccountFacts.of(session).start()
        apply(state)
        follow()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit { following?.cancel() }

    var page: (any Page)? { history.current.page }
    var route: Route { history.current.route }

    // MARK: State

    var state: WindowState {
        var state = WindowState(route)
        state.place = history.current.place
        state.back = history.back.map(\.place)
        state.forward = history.forward.map(\.place)
        state.folded = sidebar.folded
        state.sidebarTop = sidebar.top
        state.hidesSidebar = !split.fit.wantsSidebar
        state.sidebarWidth = split.savedSidebarWidth
        state.showsAgent = split.fit.wantsAgent
        state.agentWidth = split.savedAgentWidth
        return state
    }

    func apply(_ state: WindowState) {
        history = History(
            Visit(state.place), back: state.back.map(Visit.init),
            forward: state.forward.map(Visit.init))
        sidebar.restore(folded: state.folded, top: state.sidebarTop)
        split.restore(
            PaneFit(sidebar: !state.hidesSidebar, agent: state.showsAgent),
            sidebarWidth: state.sidebarWidth, agentWidth: state.agentWidth)
        showCurrent()
    }

    private func follow() {
        struct Seen: Equatable, Sendable {
            let stage: AppSession.Stage
            let accounts: [AccountSummary]
            let syncing: ObjectIdentifier?
            let isSyncing: Bool
            let result: SyncResult?
            let connections: [BankConnection]?
            let isInert: Bool
        }
        following = Task { [weak self, session] in
            let id = self?.window.map(ObjectIdentifier.init)
            let changes = Observations {
                Seen(
                    stage: session.stage, accounts: session.accounts,
                    syncing: session.sync?.asker, isSyncing: session.sync?.isSyncing ?? false,
                    result: id.flatMap { session.sync?.results[$0] },
                    connections: session.sync?.connections, isInert: session.isInert)
            }
            for await seen in changes {
                guard let self else { return }
                if seen.stage != stage { showCurrent() }
                if let route = start?.route(among: seen.accounts) {
                    start = nil
                    if route != self.route {
                        history = History(Visit(route))
                        showCurrent()
                    }
                }
                content.syncLine.show(accountCommands)
                inertBar.show(seen.isInert)
                // An account may have a new name.
                refresh()
            }
        }
    }

    // MARK: Going somewhere

    func go(_ route: Route) {
        start = nil
        // Filters a link asks for may have been changed on the page since.
        if route == self.route, route == route.sidebarRoute || route.kind != .transactions {
            return
        }
        accountCommands.leavePage()
        history.current.search = toolbar.searchText
        history.go(Visit(route))
        showCurrent()
    }

    private func move(_ step: (inout History<Visit>) -> Bool) {
        history.current.search = toolbar.searchText
        if step(&history) {
            accountCommands.leavePage()
            showCurrent()
        }
    }

    private func showCurrent() {
        stage = session.stage
        // Another sign-in has other accounts.
        AccountFacts.of(session).start()
        for visit in history.distant {
            guard let page = visit.page else { continue }
            visit.saved = page.saveState() ?? visit.saved
            visit.page = nil
        }
        let visit = history.current
        if session.stage == .signedIn {
            if visit.page == nil {
                let navigator = WindowNavigator()
                navigator.window = self
                let page = makePage(
                    visit.route, PageContext(session: session, navigator: navigator))
                if let saved = visit.saved { page.restoreState(saved) }
                if !visit.search.isEmpty { page.search(visit.search) }
                visit.page = page
            }
            if let page = visit.page { content.show(page) }
        } else {
            // What is read of it now belongs to a sign-in that is over.
            reports.cancel()
            // A page has a server as long as it lives.
            for visit in history.back + [visit] + history.forward {
                guard let page = visit.page else { continue }
                visit.saved = page.saveState() ?? visit.saved
                visit.page = nil
            }
            content.show(session.stage) { [session] in session.connect.tryAgain() }
        }
        toolbar.searchText = visit.search
        sidebar.select(visit.route)
        refresh()
        window?.invalidateRestorableState()
    }

    /// Draws what the page says of itself: the title, the switcher and its commands.
    func refresh() {
        window?.title = page?.pageTitle ?? session.title(of: route)
        window?.subtitle = page?.pageSubtitle ?? ""
        toolbar.refresh(page)
        refreshScope()
    }

    func pageChanged() {
        refresh()
        window?.invalidateRestorableState()
    }

    func search(for text: String) {
        toolbar.searchText = text
        page?.search(text)
        refreshScope()
    }

    func showView(_ id: String) {
        guard let page, page.currentView != id else { return }
        page.currentView = id
        pageChanged()
    }

    // MARK: Window

    // The minimum is the window's own frame, so this comes before any pane can hold it wider.
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        split.prepare(for: max(frameSize.width, Self.minimumSize.width))
        return frameSize
    }

    func windowDidResize(_ notification: Notification) {
        guard let window else { return }
        split.prepare(for: window.frame.width)
    }

    /// Where the window goes back to from full screen, while it is there.
    private(set) var frameBeforeFullScreen: String?

    func windowWillEnterFullScreen(_ notification: Notification) {
        frameBeforeFullScreen = window?.frameDescriptor
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) { frameBeforeFullScreen = nil }
    func windowDidExitFullScreen(_ notification: Notification) { frameBeforeFullScreen = nil }

    func windowDidResignMain(_ notification: Notification) {
        window?.invalidateRestorableState()
    }

    private static let stateKey = "WindowState"

    func window(_ window: NSWindow, willEncodeRestorableState coder: NSCoder) {
        if let data = try? JSONEncoder().encode(state) {
            coder.encode(data as NSData, forKey: Self.stateKey)
        }
    }

    func window(_ window: NSWindow, didDecodeRestorableState coder: NSCoder) {
        guard let data = coder.decodeObject(of: NSData.self, forKey: Self.stateKey),
            let state = try? JSONDecoder().decode(WindowState.self, from: data as Data)
        else { return }
        apply(state)
    }

    func windowWillClose(_ notification: Notification) {
        window?.saveFrame(usingName: Self.identifier.rawValue)
        following?.cancel()
        goToPanel?.close()
        reports.cancel()
        accountCommands.closeWindow()
        windows.closed(self)
    }

    /// The page's table takes its menus' commands while the keyboard is elsewhere, in the sidebar
    /// for example. AppKit asks this where no responder takes `action` itself.
    override func supplementalTarget(forAction action: Selector, sender: Any?) -> Any? {
        let isTables =
            action == #selector(TableCommands.toggleTableColumn)
            || action == #selector(TableCommands.sortTableByColumn)
        // A sheet is a task of its own: what is under it waits.
        if isTables, window?.attachedSheet == nil,
            let table = page.flatMap({ Self.table(in: $0.view) })
        {
            return table
        }
        return super.supplementalTarget(forAction: action, sender: sender)
    }

    /// A loop, as in every search here that calls itself: `lazy.compactMap(…).first` looks twice at
    /// what it finds, and so twice as often with every level (#152).
    static func table(in view: NSView) -> (any TableHosting)? {
        if view.isHidden { return nil }
        if let table = view as? any TableHosting, table.hasMenus { return table }
        for part in view.subviews {
            if let found = table(in: part) { return found }
        }
        return nil
    }

    // The tab bar's own button.
    override func newWindowForTab(_ sender: Any?) {
        windows.open(route, beside: self, inTab: true)
    }
}

/// Tab goes from view to view in an order that AppKit makes once, when a window opens. Pages open
/// later, and what is on them comes and goes, so the order is made anew when a key asks for it.
final class MainWindow: NSWindow {
    /// What was typed since Find, until the search field has the keyboard.
    private var held: [NSEvent]?
    private var holding: NSKeyValueObservation?
    private var giveUp: Task<Void, Never>?

    /// Keeps what is typed for `field`, which is about to get the keyboard. Until it does, a letter
    /// would go to whatever has the keyboard now, and the search would miss it.
    func holdKeys(for field: NSTextField) {
        guard field.currentEditor() == nil, held == nil else { return }
        held = []
        holding = observe(\.firstResponder) { [weak self, weak field] _, _ in
            MainActor.assumeIsolated {
                guard let self, let field, field.currentEditor() != nil else { return }
                // After AppKit has selected what the field held.
                DispatchQueue.main.async { self.passKeysOn() }
            }
        }
        giveUp = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.passKeysOn() }
        }
    }

    private func passKeysOn() {
        let keys = held ?? []
        held = nil
        holding = nil
        giveUp?.cancel()
        for key in keys { super.sendEvent(key) }
    }

    override func sendEvent(_ event: NSEvent) {
        if held != nil, event.type == .keyDown, !event.modifierFlags.contains(.command) {
            held?.append(event)
        } else {
            super.sendEvent(event)
        }
    }

    override func selectNextKeyView(_ sender: Any?) {
        orderViews()
        super.selectNextKeyView(sender)
    }

    override func selectPreviousKeyView(_ sender: Any?) {
        orderViews()
        super.selectPreviousKeyView(sender)
    }

    override func selectKeyView(following view: NSView) {
        orderViews(around: view)
        super.selectKeyView(following: view)
    }

    override func selectKeyView(preceding view: NSView) {
        orderViews(around: view)
        super.selectKeyView(preceding: view)
    }

    /// `left` is the field that Tab leaves: by then it is no longer the first responder.
    private func orderViews(around left: NSView? = nil) {
        let editor = firstResponder as? NSText
        var view = left ?? (editor?.isFieldEditor == true ? editor?.delegate as? NSView : nil)
        view = view ?? firstResponder as? NSView
        var isInRow = false
        while let now = view {
            if now is TableCellView { isInRow = true }
            // A table orders the fields of the row it edits itself.
            if isInRow, let table = now as? any TableHosting { return table.orderFields() }
            view = now.superview
        }
        recalculateKeyViewLoop()
        if let contentView { Self.leadOut(of: contentView) }
    }

    /// AppKit orders the controls in a table's rows among themselves, and from the last of them
    /// passes over what stands beside the table.
    private static func leadOut(of view: NSView) {
        if let list = view as? AttentionTable { return list.leadOutOfRows() }
        view.subviews.forEach(leadOut)
    }
}

/// A page's and the agent's way to their window, which they must not keep alive.
@MainActor
private final class WindowNavigator: Navigator {
    weak var window: MainWindowController?

    func go(_ route: Route) { window?.go(route) }
    func openInNewWindow(_ route: Route) { window?.openInNewWindow(route) }
    func search(for text: String) { window?.search(for: text) }
    func openInNewTab(_ route: Route) { window?.openInNewTab(route) }
    func pageChanged() { window?.pageChanged() }
}

extension MainWindowController: CommandHandling {
    func openInNewWindow(_ route: Route) { windows.open(route, beside: self, inTab: false) }
    func openInNewTab(_ route: Route) { windows.open(route, beside: self, inTab: true) }

    /// Syncing and New Account…, which every page has.
    var accountCommands: AccountCommands {
        AccountCommands(session: session, window: window, route: route) { [weak self] in
            self?.go($0)
        }
    }

    /// The Account menu on the account that the window shows.
    var accountOptions: AccountOptionCommands {
        AccountOptionCommands(session: session, window: window, account: route.account)
    }

    /// The page in front, wherever in the window the keyboard is.
    private var pageHandler: (any CommandHandling)? { page }

    func canPerform(_ command: CommandID) -> Bool {
        if pageHandler?.canPerform(command) == true { return true }
        if agentPane?.canPerform(command) == true { return true }
        return switch command {
        case .goBack: !history.back.isEmpty
        case .goForward: !history.forward.isEmpty
        case .nextAccount: account(1) != nil
        case .previousAccount: account(-1) != nil
        case .nextView, .previousView: (page?.views.count ?? 0) > 1
        case .toggleSidebar, .newTab: true
        case .showFilter: page?.toolbarFilter != nil
        case .find, .searchEveryAccount: page != nil
        case .goTo: session.stage == .signedIn
        case .syncNow, .syncAllAccounts, .newAccount: accountCommands.canPerform(command)
        case .exportFile:
            !reports.isBusy && (page as? any Reporting)?.report?.isExported == true
        case .pageSetup, .printPage:
            !reports.isBusy && (page as? any Reporting)?.report != nil
        case .share: !reports.isBusy && sharedTable != nil
        default: command.page != nil || accountOptions.canPerform(command)
        }
    }

    func commandTitle(_ command: CommandID) -> String? {
        if let title = pageHandler?.commandTitle(command) { return title }
        if let title = agentPane?.commandTitle(command) { return title }
        return switch command {
        case .toggleSidebar: split.showsSidebar ? "Hide Sidebar" : "Show Sidebar"
        default: accountCommands.commandTitle(command) ?? accountOptions.commandTitle(command)
        }
    }

    func commandStatus(_ command: CommandID) -> CommandStatus? {
        pageHandler?.commandStatus(command) ?? accountCommands.commandStatus(command)
    }

    func perform(_ command: CommandID) {
        if let page = pageHandler, page.canPerform(command) { return page.perform(command) }
        if let agentPane, agentPane.canPerform(command) { return agentPane.perform(command) }
        switch command {
        case .goBack: move { $0.goBack() }
        case .goForward: move { $0.goForward() }
        case .nextAccount: if let route = account(1) { go(route) }
        case .previousAccount: if let route = account(-1) { go(route) }
        case .nextView: stepView(1)
        case .previousView: stepView(-1)
        case .toggleSidebar: split.toggleSidebar(nil)
        case .newTab: newWindowForTab(nil)
        case .find: toolbar.beginSearch()
        case .showFilter: toolbar.showFilter()
        case .searchEveryAccount:
            searchEveryAccount()
            toolbar.beginSearch()
        case .goTo: showGoTo()
        case .syncNow, .syncAllAccounts, .newAccount: accountCommands.perform(command)
        case .exportFile, .pageSetup, .printPage: performReport(command)
        case .share: shareSelection()
        default:
            if let route = command.page { go(route) } else { accountOptions.perform(command) }
        }
    }

    private func performReport(_ command: CommandID) {
        guard canPerform(command), let window, let offer = (page as? any Reporting)?.report
        else { return }
        switch command {
        case .exportFile: reports.export(offer, session: session, in: window)
        case .pageSetup: reports.setUpPage(in: window)
        default: reports.print(offer, session: session, in: window)
        }
    }

    /// The account next to this one in the sidebar. From another page, Next is the first.
    private func account(_ step: Int) -> Route? {
        let ids = session.groups.flatMap(\.accounts).map(\.id)
        var next = step > 0 ? 0 : -1
        if let id = route.account, let place = ids.firstIndex(of: id) {
            next = place + step
        }
        return ids.indices.contains(next) ? .account(ids[next], transaction: nil) : nil
    }

    /// Goes around, like the system's tabs.
    private func stepView(_ step: Int) {
        guard let page, !page.views.isEmpty else { return }
        let ids = page.views.map(\.id)
        let now = page.currentView.flatMap(ids.firstIndex) ?? 0
        showView(ids[(now + step + ids.count) % ids.count])
    }
}

extension CommandID {
    /// The page that Go opens with this command.
    var page: Route? {
        switch self {
        case .goOverview: .overview
        case .goAttention: .attention
        case .goTransactions: .transactions
        case .goSpending: .spending
        case .goBills: .bills
        case .goBudgets: .budgets
        case .goInvestments: .investments
        case .goAccounts: .accounts
        default: nil
        }
    }
}
