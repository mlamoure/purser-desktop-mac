import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// The four panes of connections, categories, rules and prices, in a window that is never put on
/// the screen, on synthetic data.
@MainActor @Suite(.serialized) final class SettingsDataPaneTests {
    /// A pane works only as long as its window is there.
    private var windows: [NSWindow] = []

    private func session(member: Bool = false, hasClock: Bool = true) async -> AppSession {
        let session = AppSession(
            options: LaunchOptions(environment: [
                "PURSER_SYNTHETIC": "1", "PURSER_SYNTHETIC_ROWS": "20",
            ]), openURL: { _ in })
        if member { session.synthetic?.answerSettings(.member) }
        if !hasClock {
            session.synthetic?.answer("/clock") { _ in throw URLError(.timedOut) }
        }
        session.start()
        await wait("signed in") {
            session.stage == .signedIn && session.person != nil
                && session.sync?.hasReadConnections == true
        }
        return session
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        #expect(await happens(isTrue), what)
    }

    /// A registered pane, laid out in a window of its own.
    private func open<Pane: PaneHandling>(
        _ id: String, _: Pane.Type, _ session: AppSession
    ) throws -> (pane: Pane, controller: SettingsPaneController, window: NSWindow) {
        let registered = try #require(
            SettingsRegistry.panes(forAdministrator: true).first { $0.id == id })
        let controller = try #require(registered.make?(session) as? SettingsPaneController)
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        windows.append(window)
        controller.view.layoutSubtreeIfNeeded()
        // The window is never on the screen, so the pane is told that it shows.
        let keeper = try #require(controller.commands as? PaneKeeper<Pane>)
        keeper.follow(true)
        controller.view.layoutSubtreeIfNeeded()
        return (try #require(keeper.pane), controller, window)
    }

    private func rows<Row>(_ table: TableController<Row>) -> [Row] {
        (0..<table.table.numberOfRows).compactMap { table.row(atTableRow: $0) }
    }

    private func titles(_ menu: NSMenu?) -> [String] {
        (menu?.items ?? []).filter { !$0.isSeparatorItem }.map(\.title)
    }

    /// What starts from today waits for the household's, not the Mac's.
    @Test func nothingIsDatedBeforeTheHouseholdsDayIsKnown() async throws {
        for hasClock in [true, false] {
            let session = await session(hasClock: hasClock)
            if hasClock { await wait("the day") { session.today != nil } }
            let (pane, _, _) = try open("connections", ConnectionsPane.self, session)
            func waiting() -> FeedLine? {
                rows(pane.table).first {
                    $0.account?.isWaiting == true && $0.account?.hasDetails == true
                        && $0.account?.isAmbiguous == false
                }
            }
            await wait("listed, with the details") { waiting() != nil }
            #expect((session.today != nil) == hasClock)
            #expect(pane.canMap(waiting()) == hasClock)
            let fetches = rows(pane.table).flatMap(pane.moreActions).filter {
                $0.title == "Re-fetch a Date Range…"
            }
            #expect(!fetches.isEmpty && fetches.contains(where: \.isOn) == hasClock)

            let (rules, _, _) = try open("rules", RulesPane.self, session)
            rules.kind = .transfers
            await wait("the rules") { !rules.model.rules(.transfers).isEmpty }
            let editable = rules.model.rules(.transfers).filter { $0.actions.contains(.edit) }
            #expect(!editable.isEmpty && editable.contains { rules.can(.edit, $0) } == hasClock)
        }
    }

    // MARK: Connections

    @Test func theOutlineHoldsConnectionsBanksAndAccounts() async throws {
        let (pane, controller, _) = try open("connections", ConnectionsPane.self, await session())
        await wait("listed, with the details") {
            rows(pane.table).contains {
                $0.account?.isWaiting == true && $0.account?.hasDetails == true
            }
        }
        let lines = rows(pane.table)
        #expect(lines.contains { $0.account?.name.contains("Joint Checking") == true })
        // Nothing is selected, so − has nothing to remove.
        #expect(!pane.canPerform(.delete))
        let waiting = try #require(lines.first { $0.account?.isWaiting == true })
        pane.table.select(waiting.id, scroll: false)
        #expect(pane.canMap(pane.selection) && pane.canIgnore(pane.selection))
        #expect(controller.canPerform(.syncNow) && controller.canPerform(.syncAllAccounts))
    }

    /// SwiftUI drops the second of two changes within one frame, so a table that its view filled
    /// could stay without what came last. No view is needed for a table to have its rows.
    @Test func theTablesFollowTheirModelsWithoutAView() async throws {
        let session = await session()
        let connections = ConnectionsPane(try #require(ConnectionsModel(session: session)), session)
        let categories = CategoriesPane(try #require(CategoriesModel(session: session)), session)
        let rules = RulesPane(try #require(RulesModel(session: session)), session)
        let market = MarketPane(try #require(MarketModel(session: session)), session)
        let panes: [any PaneHandling] = [connections, categories, rules, market]
        for pane in panes { pane.resume() }
        await wait("the bank accounts, with their details") {
            rows(connections.table).contains { $0.account?.hasDetails == true }
        }
        await wait("the categories") { rows(categories.table).count > 5 }
        await wait("the rules") {
            let expected = rules.model.rules(rules.kind).map(\.id)
            return !expected.isEmpty && rows(rules.table).map(\.id) == expected
        }
        await wait("the symbols") {
            !market.model.symbols.isEmpty && rows(market.table) == market.model.symbols
        }
        for pane in panes { pane.pause() }
    }

    @Test func anAccountIsNotMappedBeforeItsDetailsAreRead() async throws {
        let session = await session()
        session.synthetic?.answer("/connections/{id}/discovered") { _ in
            throw SyntheticRefusal(status: 503, sentence: "The bank details are not there.")
        }
        let (pane, _, _) = try open("connections", ConnectionsPane.self, session)
        await wait("listed") { rows(pane.table).contains { $0.account?.isWaiting == true } }
        let waiting = try #require(rows(pane.table).first { $0.account?.isWaiting == true })
        #expect(waiting.account?.hasDetails == false)
        #expect(!pane.canMap(waiting))
        let menu = try #require(pane.table.rowMenu?([waiting]))
        menu.update()
        #expect(menu.items.first { $0.title == "Map…" }?.isEnabled == false)
    }

    @Test func aRowsMenuActsOnItsRowAndLeavesTheSelection() async throws {
        let (pane, _, _) = try open("connections", ConnectionsPane.self, await session())
        await wait("listed") { pane.table.table.numberOfRows >= 8 }
        let lines = rows(pane.table)
        let connection = try #require(lines.first)
        let ignored = try #require(lines.first { $0.account?.isIgnored == true })
        pane.table.select(connection.id, scroll: false)
        let menu = try #require(pane.table.rowMenu?([ignored]))
        #expect(titles(menu).starts(with: ["Sync Now", "Map…", "Track Again"]))
        let item = try #require(menu.items.first { $0.title == "Track Again" })
        _ = item.target?.perform(item.action, with: item)
        await wait("tracked again") {
            !rows(pane.table).contains { $0.account?.isIgnored == true }
        }
        #expect(pane.selection?.id == connection.id)
    }

    /// Where the Overview's Map Accounts… leads: the account is selected, its Map form open.
    @Test func aLinkOpensTheAccountsMapForm() async throws {
        let session = await session()
        let (pane, _, own) = try open("connections", ConnectionsPane.self, session)
        await wait("listed") { rows(pane.table).contains { $0.account?.isWaiting == true } }
        await wait("its details") {
            rows(pane.table).contains { pane.canMap($0) && $0.account?.hasDetails == true }
        }
        let waiting = try #require(rows(pane.table).first { pane.canMap($0) })
        pane.table.table.deselectAll(nil)
        pane.land(on: try #require(waiting.account?.externalID))
        #expect(pane.selection?.id == waiting.id)
        await wait("the form is open") { own.attachedSheet != nil || !own.sheets.isEmpty }
    }

    /// Asked for before the pane was ever shown.
    @Test func aLinkWaitsForThePane() {
        var landed: [String] = []
        final class Probe: PaneHandling {
            let work = PaneWork()
            let land: (String) -> Void
            init(land: @escaping (String) -> Void) { self.land = land }
            func resume() {}
            func pause() {}
            func land(on row: String) { land(row) }
            func canPerform(_ command: CommandID) -> Bool { false }
            func perform(_ command: CommandID) {}
        }
        let keeper = PaneKeeper(place: PanePlace()) { Probe { landed.append($0) } }
        keeper.land(on: "bank-1")
        #expect(landed.isEmpty)
        keeper.follow(true)
        keeper.follow(true)
        #expect(landed == ["bank-1"])
    }

    @Test func aRepairedOutageIsSaid() async throws {
        let session = await session()
        let backend = try #require(session.synthetic)
        let recorded = try #require(backend.handler(of: "/connections/{id}/sync"))
        backend.answer("/connections/{id}/sync") { request in
            let answer = try recorded(request).decode(JSONValue.self)
            return try .synthetic(
                answer.with([
                    "gap_repair": [
                        "accounts": ["assets.checking"], "start": "2026-03-01",
                        "end": "2026-05-28", "unreachable_before": nil, "deferred": nil,
                        "imported": 12,
                    ]
                ]))
        }
        let (pane, _, _) = try open("connections", ConnectionsPane.self, session)
        await wait("listed") { pane.table.table.numberOfRows >= 8 }
        #expect(pane.repairs.isEmpty)
        pane.sync(rows(pane.table).first)
        await wait("synced") { !pane.repairs.isEmpty }
        #expect(pane.repairs.map(\.imported) == [12])
    }

    // MARK: Categories

    @Test func aCategoryIsEditedInPlace() async throws {
        let (pane, _, window) = try open("categories", CategoriesPane.self, await session())
        await wait("listed") { pane.table.table.numberOfRows > 5 }
        func food() -> CategoryNode? { rows(pane.table).first { $0.path == "expenses.food" } }
        let before = try #require(food())
        let editors = try #require(pane.table.editors?(before))
        (editors.cells["name"] as? NSTextField)?.stringValue = "Eating"
        try await editors.save()
        await wait("renamed") { food()?.name == "Eating" }
        #expect(window.undoManager?.canUndo != true, "⌘Z is about typing only")
        // It is corrected by changing it again.
        let renamed = try #require(food())
        let back = try #require(pane.table.editors?(renamed))
        (back.cells["name"] as? NSTextField)?.stringValue = before.name
        try await back.save()
        await wait("as before") { food() == before }
        // An emptied name is refused beside its field.
        let again = try #require(pane.table.editors?(before))
        (again.cells["name"] as? NSTextField)?.stringValue = "  "
        await #expect(throws: FieldProblem.self) { try await again.save() }
    }

    @Test func theRootsOfTheTreeStay() async throws {
        let (pane, controller, _) = try open("categories", CategoriesPane.self, await session())
        await wait("listed") { pane.table.table.numberOfRows > 5 }
        let root = try #require(rows(pane.table).first)
        #expect(root.isRoot && pane.table.editors?(root) == nil)
        pane.table.select(root.id, scroll: false)
        #expect(!controller.canPerform(.delete) && pane.canAdd)
        let group = try #require(rows(pane.table).first { !$0.isRoot })
        pane.table.select(group.id, scroll: false)
        #expect(controller.canPerform(.delete))
        // The command is the tree's, not the AI settings'.
        pane.part = .ai
        #expect(!controller.canPerform(.delete))
    }

    @Test func aNewCategoryShowsInItsOpenGroup() async throws {
        let (pane, _, _) = try open("categories", CategoriesPane.self, await session())
        await wait("listed") { pane.table.table.numberOfRows > 5 }
        let food = try #require(rows(pane.table).first { $0.path == "expenses.food" })
        let outline = try #require(pane.table.outline)
        let place = try #require(rows(pane.table).firstIndex { $0.id == food.id })
        outline.expandItem(outline.item(atRow: place))
        let inIt = try #require(food.children.first)
        #expect(rows(pane.table).contains { $0.id == inIt.id })
        var new = NewCategory(under: food)
        new.name = "Example Snacks"
        _ = try await pane.model.add(new)
        await wait("the new one is listed") {
            rows(pane.table).contains { $0.name == "Example Snacks" }
        }
        #expect(rows(pane.table).contains { $0.id == inIt.id }, "the group is still open")
    }

    // MARK: Rules

    @Test func eachKindOfRuleHasItsOwnList() async throws {
        let (pane, _, _) = try open("rules", RulesPane.self, await session())
        await wait("read") { pane.model.hasRead && !pane.model.rules.isEmpty }
        for kind in Rule.Kind.allCases {
            pane.kind = kind
            await wait("the kind's rules") {
                rows(pane.table).map(\.id) == pane.model.rules(kind).map(\.id)
            }
        }
        pane.kind = .transfers
        let draft = try #require(rows(pane.table).first { $0.state == .draft })
        let offered = titles(pane.table.rowMenu?([draft]))
        #expect(offered.contains("Activate"))
    }

    // MARK: Market data

    @Test func benchmarksAreAddedMovedAndRemoved() async throws {
        let (pane, controller, _) = try open("market-data", MarketPane.self, await session())
        await wait("read") { pane.model.settings != nil && pane.model.hasRead }
        func symbols() -> [String] { pane.benchmarks.map(\.symbol) }
        #expect(symbols() == ["SPY"])
        pane.addBenchmark(" vti ")
        await wait("added") { symbols() == ["SPY", "VTI"] && !pane.work.isBusy }
        // One that is there is not added twice.
        pane.addBenchmark("VTI")
        #expect(!pane.work.isBusy)
        pane.moveBenchmarks([1], 0)
        await wait("moved") { symbols() == ["VTI", "SPY"] && !pane.work.isBusy }
        pane.makeDefault("SPY")
        await wait("the default") { symbols() == ["SPY", "VTI"] && !pane.work.isBusy }
        pane.part = .benchmarks
        pane.benchmark = "VTI"
        #expect(controller.canPerform(.delete))
        controller.perform(.delete)
        await wait("removed") { symbols() == ["SPY"] }
        #expect(try await pane.save(staleDays: "7.5") == PriceWords.staleProblem)
    }

    // MARK: A member

    @Test func aMemberSeesThePanesWithoutWhatOnlyAnAdministratorMayDo() async throws {
        let session = await session(member: true)
        #expect(session.person?.isAdministrator == false)
        let (connections, _, _) = try open("connections", ConnectionsPane.self, session)
        await wait("listed") { connections.table.table.numberOfRows >= 8 }
        let waiting = try #require(
            rows(connections.table).first { $0.account?.isWaiting == true })
        #expect(!connections.canMap(waiting) && !connections.canIgnore(waiting))
        let offered = titles(connections.table.rowMenu?([waiting]))
        #expect(!offered.contains("Map…"))
        #expect(connections.model.config == nil)

        let (market, _, _) = try open("market-data", MarketPane.self, session)
        await wait("the status") { market.model.hasRead }
        #expect(market.parts == [.prices, .symbols] && market.model.settings == nil)

        let (categories, _, _) = try open("categories", CategoriesPane.self, session)
        await wait("the tree") { categories.table.table.numberOfRows > 5 }
        #expect(categories.model.ai == nil && !categories.model.isAdministrator)
    }
}
