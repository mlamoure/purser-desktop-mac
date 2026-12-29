import AppKit
import Testing

@testable import PurserKit

/// What a window saves and takes back, without a screen. The quit itself is in the UI tests.
@MainActor @Suite struct WindowRestorationTests {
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

    private func make(_ state: WindowState = WindowState(.overview)) -> MainWindowController {
        MainWindowController(
            session: session, windows: windows, state: state, start: nil,
            makePage: { MainWindowTests.TestPage(route: $0, context: $1) })
    }

    private func close() {
        for controller in windows.controllers { controller.window?.close() }
    }

    // MARK: A window

    @Test func aPageThatHasNothingToSayYetKeepsWhatItWasGiven() throws {
        let place = WindowState.Place(route: .bills, page: Data([5]))
        var state = WindowState(.overview)
        state.place = place
        let window = make(state)
        let page = try #require(window.page as? MainWindowTests.TestPage)
        #expect(page.state == Data([5]))
        page.state = nil
        #expect(window.state.place == place)
        window.go(.spending)
        #expect(window.state.back.last == place)
        #expect(window.state.place.page == nil)
    }

    @Test func aStateOfAnEarlierVersionIsStillRead() throws {
        var old = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(WindowState(.budgets)))
                as? [String: Any])
        for added in ["agentWidth", "sidebarTop", "isFullScreen", "tabIndex"] { old[added] = nil }
        let data = try JSONSerialization.data(withJSONObject: old)
        #expect(try JSONDecoder().decode(WindowState.self, from: data).place.route == .budgets)
    }

    @Test func thePanesHaveTheirWidthsAlsoWhileTheyAreHidden() async throws {
        for (showsAgent, hidesSidebar) in [(true, false), (false, false), (true, true)] {
            var state = WindowState(.overview)
            state.sidebarWidth = 230
            state.agentWidth = 410
            state.showsAgent = showsAgent
            state.hidesSidebar = hidesSidebar
            let window = make()
            window.window?.setContentSize(NSSize(width: 1400, height: 700))
            window.window?.layoutIfNeeded()
            window.apply(state)
            window.window?.layoutIfNeeded()
            #expect(window.split.showsAgent == showsAgent)
            #expect(window.split.showsSidebar != hidesSidebar)
            #expect(window.state.sidebarWidth == 230)
            #expect(
                window.state.agentWidth == 410,
                "\(showsAgent) \(hidesSidebar) \(window.state.agentWidth ?? 0)")
            if !showsAgent { window.perform(.toggleAgent) }
            if hidesSidebar { window.perform(.toggleSidebar) }
            window.window?.layoutIfNeeded()
            #expect(await happens { !window.split.isMoving })
            #expect(window.split.showsAgent && window.split.showsSidebar)
            #expect(window.state.sidebarWidth == 230, "\(showsAgent) \(hidesSidebar)")
            #expect(
                window.state.agentWidth == 410,
                "\(showsAgent) \(hidesSidebar) \(window.state.agentWidth ?? 0) later")
        }
    }

    @Test func theSidebarIsWhereItWas() async throws {
        var state = WindowState(.overview)
        state.sidebarTop = 90
        let window = make(state)
        window.window?.setContentSize(NSSize(width: 1000, height: 320))
        window.window?.layoutIfNeeded()
        let sidebar = try #require(
            window.split.splitViewItems.first?.viewController as? SidebarController)
        let list = try #require(sidebar.view as? NSScrollView)
        #expect(
            await happens {
                window.window?.layoutIfNeeded()
                return list.contentView.bounds.minY + list.contentInsets.top == 90
            }, "\(list.contentView.bounds) of \(list.documentView?.frame ?? .zero)")
        #expect(window.state.sidebarTop == 90)
        list.contentView.scroll(to: NSPoint(x: 0, y: 40 - list.contentInsets.top))
        #expect(window.state.sidebarTop == 40)
    }

    @Test func theSidebarGoesBackOnceItsListIsLongEnough() async throws {
        var state = WindowState(.overview)
        state.sidebarTop = 90
        let window = make(state)
        // So tall that there is nothing to scroll.
        window.window?.setContentSize(NSSize(width: 1000, height: 1400))
        window.window?.layoutIfNeeded()
        let list = try #require(
            window.split.splitViewItems.first?.viewController.view as? NSScrollView)
        let outline = try #require(list.documentView as? NSOutlineView)
        #expect(await happens { outline.numberOfRows > 12 })
        window.window?.layoutIfNeeded()
        #expect(window.state.sidebarTop == 90, "still to come")
        window.window?.setContentSize(NSSize(width: 1000, height: 320))
        window.window?.layoutIfNeeded()
        #expect(list.contentView.bounds.minY + list.contentInsets.top == 90)
    }

    /// The accounts and the lines at the foot come after the window: the selected row is shown above
    /// them all the same, until the person scrolls.
    @Test func theSelectedAccountIsAboveTheSidebarsFoot() async throws {
        let window = make()
        window.window?.setContentSize(NSSize(width: 1000, height: 400))
        let list = try #require(
            window.split.splitViewItems.first?.viewController.view as? NSScrollView)
        let outline = try #require(list.documentView as? NSOutlineView)
        #expect(await happens { outline.numberOfRows > 12 })
        window.window?.layoutIfNeeded()
        func covered(_ row: Int) -> CGFloat {
            window.window?.layoutIfNeeded()
            return outline.rect(ofRow: row).maxY
                - (list.contentView.bounds.maxY - list.contentInsets.bottom)
        }
        let account = try #require(
            (0..<outline.numberOfRows).last { covered($0) > 0 && !outline.isGroup($0) })
        outline.selectRowIndexes([account], byExtendingSelection: false)
        outline.scrollRowToVisible(account)
        #expect(await happens { covered(account) <= 0 })
        // The foot gets a third line, as an inert copy's has.
        list.automaticallyAdjustsContentInsets = false
        list.contentInsets.bottom += 40
        #expect(await happens(within: .seconds(5)) { covered(account) <= 0 }, "\(covered(account))")
        NotificationCenter.default.post(
            name: NSScrollView.willStartLiveScrollNotification, object: list)
        list.contentInsets.bottom += 40
        try await Task.sleep(for: .milliseconds(200))
        #expect(covered(account) > 0, "the person's own place stays")
    }

    /// With scrollers that take room, as beside a mouse.
    @Test func theSidebarFitsItsPaneWhenAFoldTakesTheScrollerAway() async throws {
        let window = make()
        let list = try #require(
            window.split.splitViewItems.first?.viewController.view as? NSScrollView)
        list.scrollerStyle = .legacy
        let outline = try #require(list.documentView as? NSOutlineView)
        window.window?.setContentSize(NSSize(width: 1000, height: 560))
        #expect(await happens { outline.numberOfRows > 12 })
        window.window?.layoutIfNeeded()
        let narrow = outline.frame.width
        func fits() -> Bool {
            window.window?.layoutIfNeeded()
            return abs(outline.frame.width - list.contentView.bounds.width) <= 2
        }
        #expect(fits())
        for row in (0..<outline.numberOfRows).reversed() {
            guard let item = outline.item(atRow: row), outline.isExpandable(item) else { continue }
            outline.collapseItem(item)
        }
        #expect(await happens(fits), "\(outline.frame) in \(list.contentView.bounds)")
        #expect(outline.frame.width > narrow, "the scroller went away")
    }

    @Test func aWindowOfADisplayThatIsGoneIsOnOneThatIsThere() throws {
        let screen = try #require(NSScreen.screens.first)
        let far = NSRect(x: screen.frame.maxX + 9000, y: 4000, width: 1000, height: 700)
        let gone = NSRect(x: far.minX - 100, y: far.minY - 100, width: 2560, height: 1440)
        let words = [far, gone].flatMap { [$0.minX, $0.minY, $0.width, $0.height] }
            .map { "\(Int($0))" }.joined(separator: " ")
        var state = WindowState(.bills)
        state.frame = words + " "
        ClosedWindows(server: MainWindows.name(of: session.connect.server), windows: [state])
            .save(to: session.preferences)
        windows.reopen()
        defer { close() }
        let window = try #require(windows.controllers.first?.window)
        #expect(windows.controllers.first?.route == .bills)
        #expect(NSScreen.screens.contains { $0.visibleFrame.intersects(window.frame) })
    }

    // MARK: The end of a sign-in

    @Test func aSignInThatEndedByItselfLeavesItsWindows() throws {
        windows.open(.bills)
        windows.open(.spending)
        let routes = Set(windows.controllers.map(\.route))
        windows.closeAll(keeping: true)
        #expect(windows.controllers.isEmpty)
        windows.reopen()
        defer { close() }
        #expect(Set(windows.controllers.map(\.route)) == routes)
    }

    @Test func aPersonWhoSignsOutLeavesNothing() throws {
        windows.open(.bills)
        windows.closeAll(keeping: true)
        windows.reopen()
        windows.closeAll(keeping: false)
        windows.reopen()
        defer { close() }
        #expect(windows.controllers.map(\.route) == [.overview])
    }

    @Test func whichEndsKeepTheWindows() {
        #expect(!MainWindows.keepsWindows(at: .signIn(problem: nil)))
        #expect(!MainWindows.keepsWindows(at: .link(problem: nil)))
        #expect(!MainWindows.keepsWindows(at: .checking))
        #expect(MainWindows.keepsWindows(at: .signIn(problem: .other("The sign-in ended."))))
        #expect(MainWindows.keepsWindows(at: .identityChanged(pinned: "a", presented: "b")))
    }

    // MARK: Settings

    @Test func settingsOpensWhereItWasAfterAQuit() async throws {
        #expect(await happens { session.person != nil })
        let first = SettingsWindowController(session: session)
        first.showWindow(nil)
        first.window?.setFrameTopLeftPoint(NSPoint(x: 140, y: 620))
        first.windowDidMove(Notification(name: NSWindow.didMoveNotification))
        #expect(SettingsPlace.read(from: session.preferences)?.topLeft == NSPoint(x: 140, y: 620))

        // macOS closes every window as the app quits.
        NotificationCenter.default.post(
            name: NSApplication.willTerminateNotification, object: nil)
        first.close()
        #expect(SettingsPlace.read(from: session.preferences) != nil)

        // Its next launch.
        let second = SettingsWindowController(session: session)
        #expect(
            await happens {
                second.window.map { NSPoint(x: $0.frame.minX, y: $0.frame.maxY) }
                    == NSPoint(x: 140, y: 620)
            })
        second.close()
        #expect(SettingsPlace.read(from: session.preferences) == nil)
    }

    @Test func settingsOfADisplayThatIsGoneIsOnOneThatIsThere() async throws {
        #expect(await happens { session.person != nil })
        let far = SettingsPlace(topLeft: NSPoint(x: 90_000, y: 90_000), isInFront: true)
        far.write(to: session.preferences)
        let settings = SettingsWindowController(session: session)
        let window = try #require(settings.window)
        #expect(await happens { SettingsPlace.read(from: session.preferences) != far })
        #expect(NSScreen.screens.contains { $0.visibleFrame.intersects(window.frame) })
        settings.close()
    }

    // MARK: The toolbar

    @Test func everyItemSaysWhatItIsInEveryForm() throws {
        let window = make(WindowState(.bills))
        let toolbar = try #require(window.window?.toolbar)
        for item in toolbar.items where !item.itemIdentifier.rawValue.hasPrefix("NSToolbar") {
            let subitems = (item as? NSToolbarItemGroup)?.subitems ?? []
            for item in [item] + subitems {
                #expect(!item.label.isEmpty && !item.paletteLabel.isEmpty)
                #expect(item.toolTip?.isEmpty == false, "\(item.label)")
            }
            // As text, and in the menu of those that do not fit. A group's are its buttons'.
            if item is NSSearchToolbarItem { continue }
            let forms = subitems.isEmpty ? [item] : subitems
            for form in forms.map(\.menuFormRepresentation) {
                #expect(form?.action != nil || form?.submenu != nil, "\(item.label)")
            }
        }
        #expect(window.canPerform(.showFilter))
        window.go(.spending)
        #expect(!window.canPerform(.showFilter))
    }
}

extension NSOutlineView {
    fileprivate func isGroup(_ row: Int) -> Bool { item(atRow: row).map(isExpandable) ?? true }
}
