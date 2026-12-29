import AppKit
import Testing

@testable import PurserKit

/// An account's page in a window that is never put on the screen, on synthetic data.
@MainActor @Suite(.serialized) struct AccountPageTests {
    private final class Window: Navigator {
        var went: [Route] = []
        var searched: [String] = []
        weak var page: AccountPage?
        func go(_ route: Route) { went.append(route) }
        func openInNewWindow(_ route: Route) {}
        func openInNewTab(_ route: Route) {}
        func search(for text: String) {
            searched.append(text)
            page?.search(text)
        }
        func pageChanged() {}
    }

    private static let household = Task.detached { SyntheticBackend(rows: 6_000) }
    private let session: AppSession
    private let navigator = Window()

    init() async {
        session = AppSession(household: await Self.household.value)
        session.start()
        await wait("the session") {
            session.today != nil && !session.accounts.isEmpty && session.person != nil
        }
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        #expect(await happens(isTrue), what)
    }

    private func account(fed: Bool) throws -> String {
        let account =
            fed
            ? session.accounts.first { $0.connection != nil }
            : session.accounts.first { $0.name == "Everyday Checking" }
        let id = try #require(account?.id)
        // The arrangement an earlier test left.
        session.preferences.removeObject(forKey: "table.register.\(id)")
        return id
    }

    private func open(
        _ id: String, transaction: String? = nil, route: Route? = nil, state: Data? = nil,
        width: CGFloat = 1000
    ) async -> (AccountPage, NSWindow) {
        let page = AccountPage(
            route: route ?? .account(id, transaction: transaction),
            context: PageContext(session: session, navigator: navigator))
        navigator.page = page
        if let state { page.restoreState(state) }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 800), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = page
        window.setContentSize(NSSize(width: width, height: 800))
        window.layoutIfNeeded()
        await wait("the rows") { page.table.rows.loaded.isEmpty == false }
        window.layoutIfNeeded()
        return (page, window)
    }

    /// As the web's and the Linux app's test of the same name.
    @Test func aLargeRegisterReadsOnlyThePagesInView() async throws {
        let (page, window) = await open(try account(fed: false))
        let total = try #require(page.model?.total)
        #expect(total > 5_000 && page.table.table.numberOfRows == total)
        #expect(page.table.rows.loaded.count <= 400)
        page.table.scroll(toY: 3_000 * page.table.lineHeight)
        window.layoutIfNeeded()
        await wait("the rows in view") { page.table.rows[3_005] != nil }
        #expect(page.table.rows[1_500] == nil)
        #expect(page.table.rows.loaded.count <= 1_000)
    }

    /// Every change in Purser brings a new list of accounts, and with it a new context.
    @Test func aNewContextRewritesTheRowsAndMakesNone() async throws {
        let (page, window) = await open(try account(fed: false))
        defer { window.close() }
        let before = page.table.rows.loaded
        #expect(!before.isEmpty)
        page.model?.onContext?()
        #expect(zip(page.table.rows.loaded, before).allSatisfy { $0 === $1 })
    }

    @Test func aRowTakesTheNamesOfItsContext() async throws {
        let (page, window) = await open(try account(fed: false))
        defer { window.close() }
        var context = try #require(page.model?.context)
        let row = try #require(page.table.rows[0]?.row)
        let writing = RegisterWriting(context, canWrite: false)
        let item = RegisterItem(row, writing)
        let words = item.words.category
        let path = try #require(row.categoryPath)
        context.names = PathNames([(path: path, name: "Renamed")])
        #expect(item.words.category == words && !item.canWrite)
        writing.change(to: context, canWrite: true)
        #expect(item.words.category == "Renamed")
        #expect(item.canWrite)
    }

    /// The smallest window leaves the page 620 points beside the sidebar.
    @Test func theSmallestWindowShowsEveryColumn() async throws {
        let (page, window) = await open(try account(fed: true), width: 620)
        page.table.scrollView.scrollerStyle = .legacy
        window.layoutIfNeeded()
        let table = page.table.table
        #expect(table.frame.width <= page.table.scrollView.contentSize.width)
        let payee = try #require(table.tableColumn(withIdentifier: .init("payee")))
        #expect(payee.width >= 80, "\(payee.width)")
        // What the columns that do not grow have to hold, drawn whole by the cell itself.
        for (id, text) in [
            ("date", "Dec 25, 2026"), ("amount", "-$123,456.78"), ("balance", "$1,234,567.89"),
        ] {
            let column = table.column(withIdentifier: .init(id))
            let cell = try #require(
                table.view(atColumn: column, row: 0, makeIfNecessary: true) as? TableCellView)
            cell.layoutSubtreeIfNeeded()
            let label = try #require(cell.subviews.lazy.compactMap { $0 as? TableLabel }.first)
            label.show(text, font: .monospacedDigitSystemFont(ofSize: 13, weight: .regular))
            #expect(label.toolTip == nil, "\(id) is cut off")
        }
    }

    /// Nor does it scroll to the side with a request to the agent on a row.
    @Test func theAgentsColumnFitsTheSmallestWindow() async throws {
        let (page, window) = await open(try account(fed: true), width: 620)
        page.table.scrollView.scrollerStyle = .legacy
        window.layoutIfNeeded()
        let table = page.table.table
        page.table.show(column: AgentPin.columnID, true)
        window.layoutIfNeeded()
        #expect(table.tableColumn(withIdentifier: .init(AgentPin.columnID))?.isHidden == false)
        let room = page.table.scrollView.contentSize.width
        #expect(table.frame.width <= room, "\(table.frame.width - room) points too wide")
    }

    /// The chart's figures take a second line there, and the header makes room for it.
    @Test func theHeaderIsAsHighAsItsLines() async throws {
        let id = try account(fed: true)
        func height(_ page: AccountPage) -> CGFloat {
            page.view.bounds.height - page.table.view.frame.height
        }
        let (wide, wideWindow) = await open(id)
        let (narrow, narrowWindow) = await open(id, width: 620)
        await wait("a second line") {
            wideWindow.layoutIfNeeded()
            narrowWindow.layoutIfNeeded()
            return height(wide) > 250 && height(narrow) >= height(wide) + 12
        }
    }

    @Test func theViewsCountWhatIsNotCleared() async throws {
        let (page, _) = await open(try account(fed: true))
        #expect(page.views.map(\.title) == ["All Activity", "Not Cleared (7)", "Upcoming"])
        #expect(page.pageSubtitle?.contains("SimpleFIN") == true)
        page.currentView = "notCleared"
        await wait("its rows") { page.model?.total == 7 }
        #expect(page.currentView == "notCleared")
    }

    @Test func balancesAreShownInDateOrderOnly() async throws {
        let id = try account(fed: true)
        let (page, _) = await open(id)
        func balances() -> [String] {
            page.table.rows.loaded.compactMap { row in
                page.table.columnsByID["balance"]?.cell(row).text
            }.filter { !$0.isEmpty }
        }
        #expect(!balances().isEmpty)
        page.table.sort(by: "amount")
        await wait("the largest first") { page.table.rows[0]?.row.amount?.isNegative == false }
        #expect(page.model?.order == RegisterOrder(.amount))
        #expect(balances().isEmpty)
        // The next page of the same account asks for the order this one was left in.
        let (again, _) = await open(id)
        #expect(again.model?.order == RegisterOrder(.amount))
        again.table.sort(by: "date")
        page.table.sort(by: "date")
        #expect(again.model?.order.isUsual == true)
    }

    @Test func aMarkIsTakenAwayByMarkingAgain() async throws {
        let (page, window) = await open(try account(fed: true))
        let row = try #require(
            page.table.rows.loaded.first { $0.canMark && $0.row.status == "posted" })
        func now() -> RegisterTransaction? {
            page.table.rows.loaded.first { $0.id == row.id }?.row
        }
        page.table.select(row.id, scroll: true)
        #expect(page.canPerform(.markCleared))
        #expect(page.commandTitle(.markCleared) == "Mark as Cleared")
        page.perform(.markCleared)
        await wait("the mark") { now()?.clearingMarked == true }
        #expect(page.commandTitle(.markCleared) == "Mark as Not Cleared")
        page.perform(.markCleared)
        await wait("no mark") { now() == row.row }
        #expect(window.undoManager?.canUndo != true, "⌘Z is about typing only")
    }

    @Test func commandsFollowTheSelection() async throws {
        let (page, _) = await open(try account(fed: true))
        #expect(!page.canPerform(.showHistory) && !page.canPerform(.markCleared))
        let planned = page.table.rows.loaded.first { $0.words.schedule != nil }
        let bank = try #require(
            page.table.rows.loaded.first {
                $0.row.clearingStatus == "cleared" && !$0.row.clearingMarked
            })
        page.table.select(bank.id, scroll: false)
        #expect(page.canPerform(.showHistory) && !page.canPerform(.markCleared))
        page.perform(.useSelectionForFind)
        #expect(navigator.searched.last?.contains(bank.words.name) == true)
        if let planned {
            page.table.select(planned.id, scroll: false)
            page.perform(.goToSchedule)
            let schedule = try #require(planned.words.schedule)
            #expect(navigator.went == [.schedule(schedule.id, occurrence: nil)])
        }
    }

    @Test func aRowsMenuActsOnTheRowItIsOpenedOn() async throws {
        let (page, window) = await open(try account(fed: true))
        let rows = page.table.rows.loaded
        let markable = try #require(rows.first { $0.canMark })
        let other = try #require(rows.first { !$0.canMark && $0.id != markable.id })
        page.table.select(other.id, scroll: false)
        #expect(page.menu(for: [markable])?.items.first?.isEnabled == true)
        #expect(page.menu(for: [other])?.items.first?.isEnabled == false)
        AccountFacts.of(session).start()
        await wait("what the account offers") {
            page.menu(for: [other])?.items.contains { $0.title == "Match…" } == true
        }
        window.close()
    }

    @Test func anAccountRenamedElsewhereSaysItsOldName() async throws {
        let id = try account(fed: true)
        let (page, window) = await open(id)
        defer { window.close() }
        let client = try #require(session.client)
        let name = page.pageTitle
        func rename(_ name: String) async throws {
            _ = try await client.write(.json("PATCH", "/accounts/\(id)", ["name": .string(name)]))
            session.reads?.refresh("/accounts", "/accounts/\(id)")
        }
        try await rename("Another Name")
        await wait("the old name") { page.pageSubtitle?.hasSuffix(" · was \(name)") == true }
        try await rename(name)
    }

    @Test func aSuggestionIsSearchedFor() async throws {
        let (page, _) = await open(try account(fed: true))
        navigator.search(for: "cofee")
        await wait("the suggestion") { page.table.emptyMessage?.contains("“coffee”") == true }
        #expect(page.table.rows.count == 0)
        page.clearFilters()
        await wait("every row") { page.table.rows.count > 0 }
        #expect(navigator.searched.last == "")
    }

    @Test func aLinkedRowIsSelected() async throws {
        let id = try account(fed: true)
        let (first, _) = await open(id)
        let row = try #require(first.table.rows.loaded.dropFirst(20).first)
        let (page, _) = await open(id, transaction: row.id)
        await wait("the row") { page.table.selection.map(\.id) == [row.id] }
    }

    /// The commands ask for the selection again and again: it is gathered once, and anew when it or
    /// its rows are others.
    @Test func theSelectedRowsAreGatheredOncePerSelection() async throws {
        let (page, _) = await open(try account(fed: true))
        let rows = page.table.rows.loaded
        let view = page.table.table
        view.selectRowIndexes([3], byExtendingSelection: false)
        #expect(page.selectedRows.map(\.id) == [rows[3].id])
        view.selectRowIndexes([4, 5], byExtendingSelection: false)
        #expect(page.selectedRows.map(\.id) == [rows[4].id, rows[5].id])
        let found = page.table.selectionsFound
        for command in [CommandID.showHistory, .markCleared, .useSelectionForFind, .split] {
            _ = (page.canPerform(command), page.commandTitle(command))
        }
        #expect(page.table.selectionsFound == found)
        page.table.setPage(rows, at: 0, total: rows.count + 1)
        #expect(page.selectedRows.map(\.id) == [rows[4].id, rows[5].id])
        #expect(page.table.selectionsFound > found)
        view.deselectAll(nil)
        #expect(page.selectedRows.isEmpty)
    }

    @Test func aWindowBringsItsViewBack() async throws {
        let id = try account(fed: true)
        let (page, _) = await open(id)
        page.model?.filters = RegisterFilters(
            view: .notCleared, search: "harbor", showsVoided: true)
        page.layout.showsChart = false
        let state = try #require(page.saveState())
        // What a person searched for is not written down.
        #expect(!String(decoding: state, as: UTF8.self).contains("harbor"))
        let (again, _) = await open(id, state: state)
        #expect(again.model?.filters == RegisterFilters(view: .notCleared, showsVoided: true))
        #expect(!again.layout.showsChart)
        #expect(again.commandTitle(.toggleBalanceChart) == "Show Balance Chart")
    }

    @Test func aRouteOpensTheRegisterWithItsFiltersAndForecast() async throws {
        let id = try account(fed: true)
        let asked = RegisterFilters(view: .notCleared)
        let (page, _) = await open(id, route: .register(id, asked, forecast: 90))
        #expect(page.id == id && page.currentView == RegisterView.notCleared.rawValue)
        #expect(page.model?.filters == asked)
        await wait("the chart") { page.model?.chart?.forecast == 90 }
        // A page that comes back stands as the person left it.
        page.model?.filters.view = .all
        let (again, _) = await open(id, route: .register(id, asked), state: page.saveState())
        #expect(again.model?.filters == RegisterFilters())
    }

    @Test func aWindowBringsItsSelectionBack() async throws {
        let id = try account(fed: true)
        let (page, _) = await open(id)
        let row = try #require(page.table.rows.loaded.dropFirst(10).first)
        page.table.select(row.id, scroll: true)
        let (again, _) = await open(id, state: page.saveState())
        await wait("the row") { again.table.selection.map(\.id) == [row.id] }
    }

    @Test func aWindowBringsItsChartBack() async throws {
        let id = try account(fed: true)
        let (page, _) = await open(id)
        await wait("the chart") { page.model?.chart != nil }
        page.model?.chart?.history = "1y"
        page.model?.chart?.forecast = 90
        let state = page.saveState()
        // Another window has chosen something else since.
        page.model?.chart?.forecast = 365
        let (again, _) = await open(id, state: state)
        await wait("its range") {
            again.model?.chart?.history == "1y" && again.model?.chart?.forecast == 90
        }
    }

    @Test func memosAreASecondLine() async throws {
        session.preferences.removeObject(forKey: "register.showsMemos")
        defer { session.preferences.removeObject(forKey: "register.showsMemos") }
        let (page, _) = await open(try account(fed: true))
        let row = try #require(page.table.rows.loaded.first { $0.words.secondLine != nil })
        let memo = try #require(row.words.secondLine)
        func quiet() -> String { page.table.columnsByID["payee"]?.cell(row).secondary ?? "" }
        #expect(!quiet().contains(memo) && !page.isOn(.showMemos))
        page.perform(.showMemos)
        #expect(quiet().contains(memo) && page.isOn(.showMemos) && page.table.linesPerRow == 2)
    }

    @Test func theStatusLineAddsTheSelectionUp() async throws {
        let (page, _) = await open(try account(fed: true))
        let row = try #require(page.table.rows.loaded.first { $0.row.amount != nil })
        page.table.select(row.id, scroll: false)
        await wait("the total") {
            page.table.statusLine.text.contains("1 selected · \(row.words.amount)")
        }
        #expect(page.agentAnchors.map(\.label) == [row.words.name])
        page.table.table.selectRowIndexes([0, 1, 2], byExtendingSelection: false)
        #expect(page.agentAnchors.count == 3, "the agent is asked about each of them")
        page.table.table.selectAll(nil)
        await wait("the whole list") {
            if case .total(let totals) = page.model?.totals {
                totals.count == page.model?.total
            } else {
                false
            }
        }
    }
}
