import AppKit
import Testing

@testable import PurserKit

/// The person's own column sets in the holdings' table and its menus.
@MainActor @Suite(.serialized) struct ColumnSetPageTests {
    private let home: InvestmentsHarness

    init() async throws { home = try await InvestmentsHarness() }

    private func open(account: String? = nil) async throws -> HoldingsController {
        let view: HoldingsController
        if let account {
            let page = home.open(AccountPage.self, .account(account, transaction: nil))
            await home.wait("the views") { page.views.contains { $0.id == "holdings" } }
            page.currentView = "holdings"
            view = try #require(page.shownOwnView as? HoldingsController)
        } else {
            let page = home.open(InvestmentsPage.self, .investments)
            view = try #require(page.current as? HoldingsController)
        }
        await home.wait("the holdings") { view.table.rows.count > 0 }
        return view
    }

    private func save(_ name: String, _ columns: [HoldingColumn]) throws -> SavedColumnSet {
        let editor = ColumnSetEditor(.of(home.session.preferences), from: columns)
        editor.name = name
        return try #require(editor.save())
    }

    private func menu(_ table: HoldingsController.Table) throws -> NSMenu {
        let menu = try #require(table.headerMenu)
        menu.menuNeedsUpdate(menu.menu)
        return menu.menu
    }

    @Test func aSavedSetPutsItsColumnsInItsOrder() async throws {
        let view = try await open()
        let set = try save("Mine", [.weight, .value, .shares])
        view.choose(.saved(set))
        #expect(view.shown.ordered == [.weight, .value, .shares])
        #expect(view.table.table.tableColumns.first?.identifier.rawValue == HoldingsColumns.name)
        #expect(ColumnSetChoice.shown(view.shown.ordered, among: view.columnSets) == .saved(set))
        view.choose(.builtIn(.simple))
        #expect(view.shown.ordered == [.shares, .price, .value, .totalGain, .weight])
    }

    /// A set in another order has the room that Purser's own have, and nothing is cut.
    @Test func aSavedSetFitsTheSmallestWindow() async throws {
        let view = try await open()
        view.view.window?.setContentSize(NSSize(width: 621, height: 508))
        view.choose(.saved(try save("Mine", [.weight, .totalGain, .value, .price, .shares])))
        view.view.window?.layoutIfNeeded()
        #expect(abs(view.table.table.frame.width - view.table.visibleWidth) <= 1)
        #expect(home.cutFigures(in: view.table.table) == [])
        #expect(home.strayCells(in: view.table.table) == [])
        view.choose(.builtIn(.simple))
        view.view.window?.layoutIfNeeded()
        #expect(abs(view.table.table.frame.width - view.table.visibleWidth) <= 1)
    }

    @Test func movingAColumnByHandIsNoLongerTheSet() async throws {
        let view = try await open()
        view.choose(.saved(try save("Mine", [.weight, .value, .shares])))
        view.table.table.moveColumn(1, toColumn: 2)
        #expect(view.shown.ordered == [.value, .weight, .shares])
        #expect(ColumnSetChoice.shown(view.shown.ordered, among: view.columnSets) == nil)
    }

    @Test func theMenuHasTheSetsAboveTheColumns() async throws {
        let view = try await open()
        func item(_ title: String) throws -> NSMenuItem {
            try #require(try menu(view.table).items.first { $0.title == title })
        }
        #expect(
            try menu(view.table).items.prefix(6).map(\.title)
                == ["Simple", "Performance", "Tax", "", "New Column Set…", "Edit Column Set…"])
        // Purser's own sets are not changed.
        #expect(try item("Edit Column Set…").action == nil)
        #expect(try item("Simple").state == .on)
        let set = try save("Mine", [.weight, .value])
        view.choose(.saved(set))
        #expect(try item("Mine").state == .on && item("Simple").state == .off)
        #expect(try item("Edit Column Set…").action != nil)
        #expect(try item("Weight").representedObject as? String == "weight")
    }

    @Test func aChoiceOfColumnsIsRememberedForEachAccount() async throws {
        let set = try save("Mine", [.value, .shares])
        try await open(account: InvestmentsHarness.ira).choose(.saved(set))
        #expect(try await open(account: InvestmentsHarness.ira).shown.ordered == [.value, .shares])
        #expect(
            try await open(account: InvestmentsHarness.plan).shown.ordered
                == HoldingsColumns.order.filter(HoldingColumnSet.simple.columns.contains))
    }
}
