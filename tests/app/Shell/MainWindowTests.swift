import AppKit
import Testing

@testable import PurserKit

/// A main window that is never put on the screen, on synthetic data.
@MainActor @Suite struct MainWindowTests {
    final class TestPage: NSViewController, Page {
        let route: Route
        let context: PageContext
        var state: Data?
        var searched: [String] = []
        var performed: [CommandID] = []

        init(route: Route, context: PageContext) {
            self.route = route
            self.context = context
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { nil }

        var pageTitle: String { context.session.title(of: route) }
        var pageSubtitle: String? { "9 accounts" }
        var views: [PageView] {
            route == .bills
                ? [
                    PageView(id: "list", title: "List"),
                    PageView(id: "calendar", title: "Calendar"),
                ]
                : []
        }
        lazy var currentView: String? = views.first?.id
        var toolbarCommands: [CommandID] { route == .bills ? [.newSchedule] : [] }
        lazy var toolbarFilter: NSView? = route == .bills ? NSButton() : nil
        var agentAnchor: AgentAnchor? { nil }
        /// The page of transactions has a table.
        lazy var table = TableController<Entry>(
            name: "test", columns: Bench.columns, children: nil,
            defaults: MemoryDefaults())
        override func loadView() {
            view = NSView()
            guard route == .transactions else { return }
            addChild(table)
            view.addSubview(table.view)
        }
        func saveState() -> Data? { state }
        func restoreState(_ data: Data) { state = data }
        func search(_ text: String) { searched.append(text) }
        func canPerform(_ command: CommandID) -> Bool { command == .newSchedule }
        func perform(_ command: CommandID) { performed.append(command) }
    }

    private let session: AppSession
    private let windows: MainWindows

    init() {
        session = AppSession(
            options: LaunchOptions(environment: [
                "PURSER_SYNTHETIC": "1", "PURSER_SYNTHETIC_ROWS": "20",
            ]), openURL: { _ in })
        session.start()
        windows = MainWindows(session: session, start: nil)
    }

    private func make(
        _ state: WindowState = WindowState(.overview), start: String? = nil
    ) -> MainWindowController {
        MainWindowController(
            session: session, windows: windows, state: state, start: start.flatMap(StartPage.init),
            makePage: { TestPage(route: $0, context: $1) })
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        #expect(await happens(isTrue), what)
    }

    /// Panes move one after the other, and only while the run loop turns.
    private func settle(_ controller: MainWindowController) async throws {
        controller.window?.layoutIfNeeded()
        // AppKit's own part of a change ends with the turn after it.
        try await Task.sleep(for: .milliseconds(50))
        await wait("the panes have moved") { !controller.split.isMoving }
        try await Task.sleep(for: .milliseconds(50))
    }

    @Test func backAndForwardKeepTheNearestPages() throws {
        let window = make()
        let overview = try #require(window.page as? TestPage)
        overview.state = Data([7])
        window.go(.bills)
        let bills = try #require(window.page as? TestPage)
        window.perform(.goBack)
        #expect(window.page === overview)
        #expect(!window.canPerform(.goBack) && window.canPerform(.goForward))
        window.perform(.goForward)
        #expect(window.page === bills)
        window.go(.spending)
        // Two steps away: a new page from what the old one saved.
        window.perform(.goBack)
        window.perform(.goBack)
        #expect(window.page !== overview)
        #expect((window.page as? TestPage)?.state == Data([7]))
        #expect(window.route == .overview)
        window.go(.overview)
        #expect(window.canPerform(.goForward), "the same page again is not a step")
    }

    @Test func theTitleAndTheViewsAreThePages() {
        let window = make(WindowState(.bills))
        #expect(window.window?.title == "Bills & income")
        #expect(window.window?.subtitle == "9 accounts")
        #expect(window.canPerform(.nextView))
        window.perform(.nextView)
        #expect(window.page?.currentView == "calendar")
        window.perform(.nextView)
        #expect(window.page?.currentView == "list")
        window.perform(.previousView)
        #expect(window.page?.currentView == "calendar")
        window.perform(.newSchedule)
        #expect((window.page as? TestPage)?.performed == [.newSchedule])
        window.go(.spending)
        #expect(!window.canPerform(.nextView))
    }

    @Test func thePagesTableTakesItsMenusWhereverTheKeyboardIs() throws {
        let window = make()
        func target(_ action: Selector) -> (any TableHosting)? {
            window.supplementalTarget(forAction: action, sender: nil) as? any TableHosting
        }
        let columns = #selector(TableCommands.toggleTableColumn)
        let sort = #selector(TableCommands.sortTableByColumn)
        #expect(target(columns) == nil)

        window.go(.transactions)
        let page = try #require(window.page as? TestPage)
        #expect(target(columns) === page.table.table && target(sort) === page.table.table)
        #expect(target(#selector(NSText.copy(_:))) == nil)
        let note = NSMenuItem(title: "Note", action: columns, keyEquivalent: "")
        note.representedObject = "note"
        #expect(target(columns)?.validate(note) == true && note.state == .off)
        target(columns)?.toggleTableColumn(note)
        #expect(target(columns)?.validate(note) == true && note.state == .on)
        target(columns)?.toggleTableColumn(note)

        page.table.view.isHidden = true
        #expect(target(columns) == nil)
    }

    @Test func accountsAreNextToEachOtherAsInTheSidebar() async {
        let window = make()
        await wait("reads the accounts") { session.hasReadAccounts }
        let ids = session.groups.flatMap(\.accounts).map(\.id)
        #expect(!window.canPerform(.previousAccount))
        window.perform(.nextAccount)
        #expect(window.route == .account(ids[0], transaction: nil))
        window.perform(.nextAccount)
        #expect(window.route == .account(ids[1], transaction: nil))
        window.perform(.previousAccount)
        #expect(window.route == .account(ids[0], transaction: nil))
        window.go(.account(ids[ids.count - 1], transaction: nil))
        #expect(!window.canPerform(.nextAccount))
    }

    @Test func theStartPageWaitsForItsAccount() async {
        let window = make(start: "account:Savings")
        await wait("opens the account") { window.window?.title == "Savings" }
        #expect(!window.canPerform(.goBack))
    }

    @Test func aWindowComesBackAsItWas() async throws {
        let first = make()
        first.go(.bills)
        first.go(.spending)
        first.perform(.goBack)
        (first.page as? TestPage)?.state = Data([3])
        first.window?.setContentSize(NSSize(width: 1300, height: 700))
        first.perform(.toggleAgent)
        first.perform(.toggleSidebar)
        try await settle(first)
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        let window = try #require(first.window)
        first.window(window, willEncodeRestorableState: archiver)
        archiver.finishEncoding()

        let second = make()
        second.window?.setContentSize(NSSize(width: 1300, height: 700))
        let coder = try NSKeyedUnarchiver(forReadingFrom: archiver.encodedData)
        second.window(try #require(second.window), didDecodeRestorableState: coder)
        #expect(second.route == .bills)
        #expect((second.page as? TestPage)?.state == Data([3]))
        #expect(second.canPerform(.goBack) && second.canPerform(.goForward))
        #expect(second.split.showsAgent && !second.split.showsSidebar)
        #expect(second.state == first.state)
    }

    @Test func panesGiveWayInAShortWindow() async throws {
        let controller = make()
        let window = try #require(controller.window)
        #expect(window.minSize == NSSize(width: 900, height: 560))
        window.setContentSize(NSSize(width: 1300, height: 700))
        controller.perform(.toggleAgent)
        try await settle(controller)
        #expect(controller.split.showsAgent && controller.split.showsSidebar)
        #expect(controller.commandTitle(.toggleAgent) == "Hide Agent")
        for (width, sidebar, agent) in [
            (1000, true, false), (900, true, false), (700, false, false), (900, true, false),
            (1300, true, true),
        ] {
            window.setFrame(NSRect(x: 0, y: 0, width: width, height: 700), display: false)
            window.layoutIfNeeded()
            #expect(window.frame.width == CGFloat(width))
            #expect(controller.split.showsSidebar == sidebar, "\(width)")
            #expect(controller.split.showsAgent == agent, "\(width)")
        }
    }

    @Test func openingAPaneKeepsTheWindowsSize() async throws {
        let controller = make()
        let window = try #require(controller.window)
        try await settle(controller)
        for (width, both) in [(CGFloat(900), false), (1100, true), (1300, true)] {
            window.setFrame(NSRect(x: 0, y: 0, width: width, height: 600), display: false)
            try await settle(controller)
            controller.perform(.toggleAgent)
            try await settle(controller)
            #expect(window.frame.width == width)
            #expect(controller.split.showsAgent)
            #expect(controller.split.showsSidebar == both, "\(width)")
            controller.perform(.toggleAgent)
            try await settle(controller)
            #expect(window.frame.width == width)
            #expect(controller.split.showsSidebar && !controller.split.showsAgent)
        }
    }

    /// While an edge is dragged, what the panes hold on to is all that stops it.
    @Test func nothingHoldsTheWindowWiderThanItsMinimum() throws {
        let controller = make()
        let window = try #require(controller.window)
        window.setContentSize(NSSize(width: 1300, height: 700))
        controller.perform(.toggleAgent)
        window.layoutIfNeeded()
        let least = PaneFit.sidebar.lowerBound + PaneFit.leastContent + PaneFit.agent.lowerBound
        #expect(least <= MainWindowController.minimumSize.width)
        let widths = controller.split.splitViewItems.map(\.minimumThickness)
        #expect(widths.reduce(0, +) == least)
    }

    /// VoiceOver finds what is under the pointer this way.
    @Test func thePointerFindsAWholeRow() async throws {
        let controller = make()
        await wait("reads the accounts") { session.hasReadAccounts }
        let window = try #require(controller.window)
        window.layoutIfNeeded()
        func find(_ view: NSView) -> NSOutlineView? {
            view as? NSOutlineView ?? view.subviews.lazy.compactMap(find).first
        }
        let outline = try #require(window.contentView.flatMap(find))
        await wait("shows the accounts") { outline.numberOfRows > Route.pages.count }
        for row in [3, 8] {
            let cell = try #require(
                outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell)
            for x in [0.1, 0.5, 0.95] {
                let point = NSPoint(x: cell.bounds.width * x, y: cell.bounds.midY)
                let place = window.convertPoint(toScreen: cell.convert(point, to: nil))
                let hit = window.accessibilityHitTest(place)
                #expect(hit as? NSView === cell)
                let inside = cell.superview?.convert(point, from: cell) ?? point
                #expect(cell.hitTest(inside) === cell)
            }
        }
    }

    /// macOS 26 tints what a selected row leaves to it, and with increased contrast in dark the
    /// tint cannot be read.
    @Test func aSelectedRowOfTheSidebarSetsItsOwnColours() {
        let cell = SidebarCell()
        let row = SidebarRow(id: .page(.overview), title: "Overview", symbol: "house")
        cell.show(row, values: session.values)
        #expect(cell.textField?.textColor == .labelColor)
        let icon = cell.imageView?.image
        #expect(icon != nil)
        cell.backgroundStyle = .emphasized
        #expect(cell.textField?.textColor == .alternateSelectedControlTextColor)
        #expect(cell.imageView?.image != icon)
        cell.backgroundStyle = .normal
        #expect(cell.textField?.textColor == .labelColor)
        #expect(cell.imageView?.image == icon)
        // New figures arrive while it is selected.
        cell.backgroundStyle = .emphasized
        cell.show(row, values: session.values)
        #expect(cell.textField?.textColor == .alternateSelectedControlTextColor)
    }

    @Test func settingsIsNamedAfterItsPane() async throws {
        await wait("knows who is signed in") { session.person != nil }
        let settings = SettingsWindowController(session: session)
        settings.fill()
        let tabs = try #require(settings.window?.contentViewController as? NSTabViewController)
        #expect(tabs.tabViewItems.count == 10)
        #expect(tabs.tabViewItems.contains { $0.label == settings.window?.title })
        tabs.selectedTabViewItemIndex = 3
        #expect(settings.window?.title == "Categories")
        tabs.selectedTabViewItemIndex = 0
        #expect(settings.window?.title == "Overview")
    }

    @Test func theToolbarHasEveryItemWithAName() throws {
        let window = make(WindowState(.bills))
        let toolbar = try #require(window.window?.toolbar)
        #expect(toolbar.allowsUserCustomization && toolbar.autosavesConfiguration)
        let own = toolbar.items.filter { !$0.itemIdentifier.rawValue.hasPrefix("NSToolbar") }
        #expect(
            own.map(\.label)
                == [
                    "Back/Forward", "View", "Page Commands", "Filter", "Account Options", "Search",
                    "Ask", "Agent",
                ])
        #expect(own.filter(\.isHidden).map(\.label) == ["Account Options"])
        window.go(.spending)
        #expect(
            own.filter(\.isHidden).map(\.label)
                == ["View", "Page Commands", "Filter", "Account Options"])
        window.go(.account("a", transaction: nil))
        #expect(!own.filter(\.isHidden).map(\.label).contains("Account Options"))
    }

    @Test func aSearchStaysWithItsPageAndOffTheDisk() throws {
        let window = make()
        window.toolbar.searchText = "groceries"
        window.go(.bills)
        #expect(window.toolbar.searchText.isEmpty)
        window.perform(.goBack)
        #expect(window.toolbar.searchText == "groceries")
        let saved = String(decoding: try JSONEncoder().encode(window.state), as: UTF8.self)
        #expect(!saved.contains("groceries"))
    }

    @Test func aRoutesSearchIsInTheFieldAndOnThePage() throws {
        let window = make()
        window.go(.transactionsSearch("groceries"))
        let page = try #require(window.page as? TestPage)
        #expect(window.toolbar.searchText == "groceries" && page.searched == ["groceries"])
        window.perform(.searchEveryAccount)
        #expect(window.page === page, "it is the page of every account already")
        let data = try JSONEncoder().encode(window.state)
        #expect(!String(decoding: data, as: UTF8.self).contains("groceries"))
        let state = try JSONDecoder().decode(WindowState.self, from: data)
        #expect(make(state).route == .transactions)
        // What the route says besides comes back.
        window.go(.schedule("s", occurrence: "2026-12-28"))
        #expect(window.state.place.route == .schedule("s", occurrence: "2026-12-28"))
        // A page far back is made anew, and searched again.
        for route in [Route.spending, .budgets, .overview] { window.go(route) }
        for _ in 0..<4 { window.perform(.goBack) }
        let again = try #require(window.page as? TestPage)
        #expect(again !== page && again.searched == ["groceries"])
    }

    @Test func tabReachesAPageThatOpensAfterItsWindow() throws {
        let window = make()
        let frame = try #require(window.window)
        frame.layoutIfNeeded()
        let sidebar = try #require(frame.contentView.flatMap(Self.outline))
        window.go(.transactions)
        frame.layoutIfNeeded()
        let page = try #require(window.page as? TestPage)
        frame.makeFirstResponder(sidebar)
        frame.selectNextKeyView(nil)
        #expect(frame.firstResponder === page.table.table)
        frame.selectPreviousKeyView(nil)
        #expect(frame.firstResponder === sidebar)
    }

    private static func outline(in view: NSView) -> NSOutlineView? {
        (view as? NSOutlineView) ?? view.subviews.lazy.compactMap(outline).first
    }

    @Test func aClosedWindowIsLetGo() async {
        weak var gone: MainWindowController?
        weak var page: NSViewController?
        autoreleasepool {
            let window = make()
            window.go(.bills)
            gone = window
            page = window.page
            window.close()
        }
        await wait("lets go of the window and its page") { gone == nil && page == nil }
    }

    /// The toolbar opens the search field before it gives it the keyboard.
    @Test func whatIsTypedBeforeTheSearchFieldHasTheKeyboardGetsThere() async throws {
        let window = MainWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let field = NSSearchField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        window.contentView?.addSubview(field)
        func type(_ text: String) throws {
            window.sendEvent(
                try #require(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, characters: text,
                        charactersIgnoringModifiers: text, isARepeat: false, keyCode: 0)))
        }
        window.holdKeys(for: field)
        try type("c")
        try type("o")
        #expect(field.currentEditor() == nil)
        window.makeFirstResponder(field)
        // Typed before the kept letters are passed on: it waits its turn.
        try type("f")
        while field.currentEditor()?.string.count != 3 { await Task.yield() }
        try type("f")
        #expect(field.currentEditor()?.string == "coff")
    }
}
