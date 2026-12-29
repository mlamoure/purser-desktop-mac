import AppKit
import SwiftUI
import Testing

@testable import PurserKit

@MainActor @Suite struct OverviewTests {
    private struct Went: Navigator {
        let to: @MainActor (Route) -> Void
        func go(_ route: Route) { to(route) }
        func openInNewWindow(_ route: Route) {}
        func search(for text: String) {}
        func openInNewTab(_ route: Route) {}
        func pageChanged() {}
    }

    /// The page of the synthetic household in a window that is never put on screen.
    private func open(
        size: NSSize = NSSize(width: 960, height: 700), saved: Data? = nil,
        went: @escaping @MainActor (Route) -> Void = { _ in }
    ) async throws -> (page: OverviewPage, window: NSWindow) {
        let session = AppSession(
            options: LaunchOptions(environment: [
                "PURSER_SYNTHETIC": "1", "PURSER_SYNTHETIC_ROWS": "20",
            ]), openURL: { _ in })
        session.start()
        try await until { session.stage == .signedIn && session.today != nil }
        let page = OverviewPage(
            route: .overview, context: PageContext(session: session, navigator: Went(to: went)))
        if let saved { page.restoreState(saved) }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = page
        window.setContentSize(size)
        try await until {
            window.layoutIfNeeded()
            // The lists are there from the start; their rows come as they are read.
            let lists = tables(in: page.view)
            return lists.count == 2 && lists.allSatisfy { $0.numberOfRows > 0 }
                && page.decisions?.model.items.count == 3 && !isReading(page)
                && deciding(page).numberOfRows == page.decisions?.lines.count
        }
        return (page, window)
    }

    private func isReading(_ page: OverviewPage) -> Bool {
        page.decisions?.model.groups.contains { $0.isReading } != false
    }

    /// The list of the first items that need attention.
    private func deciding(_ page: OverviewPage) -> AttentionTable {
        func find(_ view: NSView) -> AttentionTable? {
            view as? AttentionTable ?? view.subviews.lazy.compactMap(find).first
        }
        return find(page.view) ?? AttentionTable()
    }

    private func press(_ key: NSEvent.SpecialKey, in window: NSWindow) throws {
        let text = String(key.unicodeScalar)
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: text,
                charactersIgnoringModifiers: text, isARepeat: false, keyCode: 0))
        window.firstResponder?.keyDown(with: event)
    }

    private func until(_ isTrue: () -> Bool) async throws {
        try #require(await happens(isTrue), "not in time")
    }

    private func tables(in view: NSView) -> [KitTableView] {
        view.subviews.flatMap { ($0 as? KitTableView).map { [$0] } ?? tables(in: $0) }
    }

    @Test func theLedgersDayIsUnderTheTitle() async throws {
        let (page, _) = try await open()
        #expect(page.pageTitle == "Overview")
        #expect(page.pageSubtitle?.contains("2026") == true)
        #expect(page.pageSubtitle?.contains("26") == true)
        #expect(page.toolbarCommands == [.syncAllAccounts])
    }

    @Test func editAndReturnOpenTheRowInItsRegister() async throws {
        var routes: [Route] = []
        let (page, window) = try await open { routes.append($0) }
        let recent = try #require(tables(in: page.view).first { $0.headerView != nil })
        #expect(!page.canPerform(.editTransaction))
        window.makeFirstResponder(recent)
        #expect(!page.canPerform(.editTransaction))
        recent.selectRowIndexes([1], byExtendingSelection: false)
        #expect(page.canPerform(.editTransaction))
        page.perform(.editTransaction)
        guard case .account(_, transaction: .some) = routes.first else {
            Issue.record("went to \(routes)")
            return
        }
        #expect(page.agentAnchor?.anchor["kind"] == "transaction")
        recent.selectRowIndexes([1, 2], byExtendingSelection: false)
        #expect(!page.canPerform(.editTransaction))
        window.makeFirstResponder(nil)
        #expect(page.agentAnchor?.anchor["kind"] == "page")
    }

    private func decoded<T: Decodable>(_ value: JSONValue) throws -> T {
        try Coding.decoder.decode(T.self, from: Coding.encoder.encode(value))
    }

    @Test func bothListsSayWhatChanged() throws {
        let session = AppSession(household: SyntheticBackend(rows: 1))
        let tables = OverviewTables(values: { session.values }, defaults: MemoryDefaults())
        func row(_ amount: String) throws -> OverviewRow {
            let row: JSONValue = [
                "id": "t1", "date": "2026-12-10", "payee": "Contoso Coffee",
                "status": "expected", "amount": .string(amount), "needs_review": false,
                "is_transfer": false, "origin": "manual", "created_at": "2026-12-10T10:00:00Z",
            ]
            return OverviewRow(
                try decoded(row), names: PathNames([(path: "assets.a", name: "A")]), accounts: [:])
        }
        let (old, new) = (try row("-4.50"), try row("-5.00"))
        for (table, show) in [
            (tables.coming, tables.show(coming:)), (tables.recent, tables.show(recent:)),
        ] {
            show([old])
            let payee = try #require(table.columnsByID["payee"])
            #expect(payee.cell(old).help == nil)
            show([new])
            #expect(payee.cell(new).secondary?.hasPrefix("was -$4.50") == true)
            #expect(table.spoken?(new).hasSuffix("was -$4.50") == true)
        }
    }

    @Test func theFirstItemsHaveTheirButtons() async throws {
        let (page, window) = try await open()
        let table = deciding(page)
        let model = try #require(page.decisions?.model)
        #expect(model.items.count == 3 && model.leavesOut)
        #expect(model.openID == model.items[0].id)
        #expect(page.decisions?.lines.first { $0.isOpen }?.item?.buttons.isEmpty == false)
        // As tall as its rows: nothing scrolls inside the page.
        try await until {
            window.layoutIfNeeded()
            let height = table.rect(ofRow: table.numberOfRows - 1).maxY
            return abs((table.enclosingScrollView?.frame.height ?? 0) - height) < 1
        }
        window.makeFirstResponder(table)
        try press(.downArrow, in: window)
        #expect(model.openID == model.items[1].id)
    }

    /// VoiceOver goes from a line to its words and buttons, not through a group without a name.
    @Test func everyLineHasOnlyNamedParts() async throws {
        let (page, _) = try await open()
        let list = deciding(page)
        for row in 0..<list.numberOfRows {
            let cell = try #require(list.view(atColumn: 0, row: row, makeIfNecessary: true))
            #expect(!cell.subviews.isEmpty)
            #expect(cell.subviews.allSatisfy { !$0.isAccessibilityElement() }, "row \(row)")
        }
    }

    private final class Stop: NSView {
        override var canBecomeKeyView: Bool { true }
    }

    @Test func theLastControlOfTheRowsLeadsOutOfTheList() {
        let list = AttentionTable(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        let after = Stop()
        let fields = [60, 10, 160].map {
            Stop(frame: NSRect(x: $0, y: 20, width: 40, height: 20))
        }
        fields.forEach(list.addSubview)
        list.nextKeyView = after
        list.leadOutOfRows()
        #expect(fields[2].nextKeyView === after)
        #expect(fields[0].nextKeyView == nil && fields[1].nextKeyView == nil)
    }

    @Test func itsCommandsAreTheOpenItemsWhileItsListHasTheKeyboard() async throws {
        var routes: [Route] = []
        let (page, window) = try await open { routes.append($0) }
        let model = try #require(page.decisions?.model)
        let bill = try #require(model.items.first { model.linkedSchedule($0.id) != nil })
        model.open(bill.id)
        #expect(!page.canPerform(.goToSchedule))
        window.makeFirstResponder(deciding(page))
        #expect(page.canPerform(.goToSchedule))
        page.perform(.goToSchedule)
        #expect(routes == [.schedule(try #require(model.linkedSchedule(bill.id)), occurrence: nil)])
    }

    @Test func linksSayWhereToLand() async throws {
        var routes: [Route] = []
        let (page, window) = try await open { routes.append($0) }
        let coming = try #require(tables(in: page.view).first { $0.headerView == nil })
        window.makeFirstResponder(coming)
        for row in 0..<coming.numberOfRows {
            coming.selectRowIndexes([row], byExtendingSelection: false)
            if page.canPerform(.goToSchedule) { break }
        }
        page.perform(.goToSchedule)
        guard case .schedule(_, occurrence: .some) = routes.first else {
            Issue.record("went to \(routes)")
            return
        }
        // The account's chart opens with the days that Coming up looks ahead.
        let account = AccountSummary(id: "a", name: "Checking", type: "checking", balance: nil)
        page.links.forecast(account)
        #expect(routes.last == .register("a", RegisterFilters(), forecast: OverviewModel.days))
        // Map Accounts… opens the first account's form.
        let open = SettingsRegistry.open
        defer { SettingsRegistry.open = open }
        var settings: [String?] = []
        SettingsRegistry.open = { settings += [$0, $1] }
        page.links.open(.map, account: "bank-1")
        page.links.open(.agent, account: "bank-1")
        #expect(settings == ["connections", "bank-1", "agents", nil])
    }

    @Test func theSelectionComesBackAndNoWordsAreKept() async throws {
        let (page, _) = try await open()
        let recent = try #require(tables(in: page.view).first { $0.headerView != nil })
        recent.selectRowIndexes([2], byExtendingSelection: false)
        let saved = try #require(page.saveState())
        // Data inside JSON is base 64, so the tables' own state is looked at.
        let parts = try #require(
            try JSONSerialization.jsonObject(with: saved) as? [String: Any])
        let inner = try #require(
            (parts["recent"] as? String).flatMap { Data(base64Encoded: $0) })
        #expect(!String(decoding: inner, as: UTF8.self).contains("Exxon"))
        let (again, _) = try await open(saved: saved)
        let table = try #require(tables(in: again.view).first { $0.headerView != nil })
        #expect(table.selectedRowIndexes == [2])
    }

    @Test func theGroupsStandInTwoColumnsOrOne() async throws {
        func recentAndComing(_ width: CGFloat) async throws -> (CGRect, CGRect) {
            let (page, window) = try await open(size: NSSize(width: width, height: 700))
            try await until {
                window.layoutIfNeeded()
                return tables(in: page.view).count == 2
            }
            let lists = tables(in: page.view)
            let recent = try #require(lists.first { $0.headerView != nil })
            // The narrower columns of Coming up: a date, a name and an amount.
            let coming = try #require(
                lists.first { $0.headerView == nil })
            return (
                recent.convert(recent.bounds, to: page.view),
                coming.convert(coming.bounds, to: page.view)
            )
        }
        let (wide, right) = try await recentAndComing(960)
        #expect(right.minX > 400 && wide.width > 850 && right.width < 480)
        let (narrow, below) = try await recentAndComing(660)
        #expect(abs(narrow.minX - below.minX) < 1 && abs(narrow.width - below.width) < 1)
    }
}
