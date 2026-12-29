import AppKit
import Testing

@testable import PurserKit

/// Spending in windows that are never put on the screen.
@MainActor @Suite(.serialized) struct SpendingPageTests {
    private final class Window: Navigator {
        var went: [Route] = []
        var tabs: [Route] = []
        /// Kept for the whole test: a page without its window does nothing it is told.
        var windows: [NSWindow] = []
        func go(_ route: Route) { went.append(route) }
        func openInNewWindow(_ route: Route) {}
        func openInNewTab(_ route: Route) { tabs.append(route) }
        func search(for text: String) {}
        func pageChanged() {}
    }

    private let session: AppSession
    private let navigator = Window()

    init() async throws {
        try await self.init(SyntheticBackend(rows: 200))
    }

    private init(_ household: SyntheticBackend) async throws {
        session = AppSession(
            connect: ConnectFlow(store: MemoryStore(), openURL: { _ in }), synthetic: household,
            // Its own remembered tables: other suites run at the same time.
            preferences: MemoryDefaults())
        session.start()
        await wait("the session") { session.today != nil && session.person != nil }
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        #expect(await happens(isTrue), what)
    }

    private func make(
        _ route: Route = .spending, state: Data? = nil,
        size: NSSize = NSSize(width: 900, height: 800)
    ) -> (SpendingPage, NSWindow) {
        let page = SpendingPage(
            route: route, context: PageContext(session: session, navigator: navigator))
        if let state { page.restoreState(state) }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = page
        navigator.windows.append(window)
        window.setContentSize(size)
        window.layoutIfNeeded()
        return (page, window)
    }

    private func open(
        _ route: Route = .spending, state: Data? = nil,
        size: NSSize = NSSize(width: 900, height: 800)
    ) async -> (SpendingPage, NSWindow) {
        let (page, window) = make(route, state: state, size: size)
        await wait("the rows") { page.table.rows.count > 0 && page.model.chart != nil }
        window.layoutIfNeeded()
        return (page, window)
    }

    private func names(_ table: SpendingPage.Table) -> [String] {
        (0..<table.table.numberOfRows).compactMap { table.row(atTableRow: $0)?.name }
    }

    @Test func thePageSaysItsPeriodAndListsTheTotalLast() async throws {
        let (page, _) = await open()
        #expect(page.pageTitle == "Spending" && page.pageSubtitle == "December 1 to 26, 2026")
        #expect(page.views.map(\.title) == ["Categories", "Payees"])
        #expect(page.categories.columns.map(\.title) == ["Category", "Share", "Change", "Amount"])
        #expect(page.payees.columns.map(\.title) == ["Payee", "Share", "Change", "Amount"])
        #expect(names(page.categories).first == "Housing")
        #expect(names(page.categories).last == "Total")
        // The total is not one of the categories, and stays last in another order.
        let count = page.categories.table.numberOfRows - 1
        #expect(page.categories.statusLine.text == "\(count) categories")
        page.categories.sort(by: "name")
        #expect(names(page.categories).first == "Auto" && names(page.categories).last == "Total")
        page.categories.sort(by: "amount")
        #expect(names(page.categories).first == "Housing")
    }

    /// Beside the sidebar in the smallest window, 900 by 560.
    @Test func theSmallestWindowShowsEveryColumnAndSomeRows() async throws {
        let (page, window) = await open(size: NSSize(width: 620, height: 508))
        page.table.scrollView.scrollerStyle = .legacy
        await wait("the header") {
            window.layoutIfNeeded()
            return page.table.view.frame.height < 300
        }
        let scroll = page.table.scrollView
        let table = page.table.table
        #expect(
            table.frame.width <= scroll.contentSize.width,
            "\(table.tableColumns.map { "\($0.identifier.rawValue) \($0.width) \($0.minWidth)" })")
        let change = try #require(table.tableColumn(withIdentifier: .init("change")))
        #expect(change.width >= 214)
        let rows = (scroll.frame.height - 28) / page.table.lineHeight
        #expect(rows >= 4, "\(rows) rows, \(page.view.frame) \(page.table.view.frame)")
    }

    @Test func aCategoryOpensInPlace() async throws {
        let (page, _) = await open()
        let housing = try #require(page.categories.node("expenses.housing"))
        page.categories.outline?.expandItem(housing)
        await wait("what is under it") {
            names(page.categories).contains("Housing (not in a sub-category)")
        }
        #expect(names(page.categories).contains("Mortgage interest"))
        // Those lines follow the period.
        page.perform(.lastMonth)
        await wait("November") {
            page.pageSubtitle == "November 2026" && !page.model.figuresAreStale
                && names(page.categories).contains("Mortgage interest")
        }
        page.categories.outline?.collapseItem(page.categories.node("expenses.housing"))
        await wait("closed") { !names(page.categories).contains("Mortgage interest") }
    }

    @Test func aRowOpensItsTransactionsAndComingBackFindsItAgain() async throws {
        let (page, _) = await open()
        page.categories.outline?.expandItem(page.categories.node("expenses.housing"))
        await wait("what is under it") { names(page.categories).contains("Mortgage interest") }
        page.categories.select("expenses.housing.mortgage_interest", scroll: true)
        let row = try #require(page.categories.selection.first)
        page.categories.onOpen?(row)
        #expect(
            navigator.went.last?.webPath
                == "/transactions?category=expenses.housing.mortgage_interest"
                + "&start=2026-12-01&end=2026-12-26")
        let state = try #require(page.saveState())
        let (again, _) = await open(state: state)
        await wait("the same row") { again.categories.selection.map(\.id) == [row.id] }
        #expect(again.categories.openPaths == [["expenses.housing"]])
    }

    @Test func whatTheWindowRemembersHasNoPayee() async throws {
        let (page, _) = await open()
        page.currentView = "payees"
        await wait("the payees") { page.payees.rows.count > 0 }
        #expect(page.payees.view.superview != nil && page.categories.view.superview == nil)
        let name = try #require(page.payees.rows.loaded.first?.name)
        page.payees.select("payee:\(name)", scroll: true)
        let state = try #require(page.saveState())
        #expect(!String(decoding: state, as: UTF8.self).contains(name))
        let (again, _) = await open(state: state)
        #expect(again.currentView == "payees")
        #expect(again.agentAnchors.isEmpty)
    }

    @Test func theOverviewsLinkSelectsItsCategory() async throws {
        let (page, _) = await open(.spending(category: "expenses.utilities"))
        await wait("the row") {
            page.categories.selection.map(\.id) == ["expenses.utilities"]
        }
        #expect(page.model.query.category == "expenses.utilities")
        let anchor = try #require(page.agentAnchor)
        #expect(anchor.anchor["category"]?.stringValue == "expenses.utilities")
        #expect(page.agentFilters == ["chart": "expenses.utilities"])
        OverviewLinks(navigator: navigator, view: { nil }).open(.category("expenses.auto"))
        #expect(navigator.went == [.spending(category: "expenses.auto")])
    }

    @Test func thePeriodIsInTheMenuBarToo() async throws {
        let (page, _) = await open()
        #expect(page.canPerform(.previousPeriod) && !page.canPerform(.nextPeriod))
        #expect(page.isOn(.thisMonth) && !page.isOn(.customDates))
        page.perform(.previousPeriod)
        #expect(page.isOn(.lastMonth) && page.canPerform(.nextPeriod))
        page.perform(.nextPeriod)
        page.perform(.customDates)
        #expect(page.isOn(.customDates) && page.model.customDates != nil)
        #expect(!page.canPerform(.syncNow))
    }

    @Test func aRowsMenuLeadsToItsTransactions() async throws {
        let (page, _) = await open()
        let total = try #require(page.categories.rows.loaded.last)
        let menu = try #require(page.menu(for: [total]))
        #expect(
            menu.items.map(\.title).prefix(3) == [
                "View Transactions", "View Transactions in New Tab",
                "View Transactions in New Window",
            ])
        page.open(total, inTab: true)
        #expect(
            navigator.tabs.last?.webPath
                == "/transactions?category=expenses&start=2026-12-01&end=2026-12-26")
    }

    @Test func aSearchNarrowsTheTable() async throws {
        let (page, _) = await open()
        page.search("util")
        await wait("one row") { names(page.categories) == ["Utilities"] }
        page.search("nothing like it")
        await wait("none") { page.categories.emptyMessage == "No categories match." }
        page.search("")
        await wait("all") { names(page.categories).last == "Total" }
    }

    @Test func withoutSpendingThePageSaysWhatItIsFor() async throws {
        let bench = try await Self(SyntheticBackend(rows: 0, scene: .empty))
        let (page, _) = bench.make()
        await bench.wait("the empty page") { page.model.isEmpty && page.view.subviews.count == 3 }
        #expect(page.view.subviews[0].isHidden && page.view.subviews[1].isHidden)
        #expect(!page.canPerform(.previousPeriod))
    }
}
