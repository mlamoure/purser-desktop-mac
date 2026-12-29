import AppKit
import Testing

@testable import PurserKit

/// Transactions and a selection link in windows that are never put on the screen.
@MainActor @Suite(.serialized) struct TransactionsPageTests {
    private final class Window: Navigator {
        var went: [Route] = []
        weak var page: (any Page)?
        /// Kept for the whole test: a page without its window does nothing it is told.
        var windows: [NSWindow] = []
        func go(_ route: Route) { went.append(route) }
        func openInNewWindow(_ route: Route) {}
        func openInNewTab(_ route: Route) {}
        func search(for text: String) { page?.search(text) }
        func pageChanged() {}
    }

    private static let household = Task.detached { SyntheticBackend(rows: 6_000) }
    private let session: AppSession
    private let navigator = Window()

    init() async throws {
        session = AppSession(
            connect: ConnectFlow(store: MemoryStore(), openURL: { _ in }),
            synthetic: await Self.household.value)
        session.start()
        await wait("the session") {
            session.today != nil && !session.accounts.isEmpty && session.person != nil
        }
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        #expect(await happens(isTrue), what)
    }

    private func show(_ page: any Page, width: CGFloat) -> NSWindow {
        navigator.page = page
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 800), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = page
        navigator.windows.append(window)
        window.setContentSize(NSSize(width: width, height: 800))
        window.layoutIfNeeded()
        return window
    }

    private func open(
        _ filters: TransactionFilters = TransactionFilters(), state: Data? = nil,
        width: CGFloat = 1000
    ) async -> (TransactionsPage, NSWindow) {
        let page = TransactionsPage(
            route: .transactions(matching: filters),
            context: PageContext(session: session, navigator: navigator))
        if let state { page.restoreState(state) }
        let window = show(page, width: width)
        await wait("the rows") { page.table.rows.loaded.isEmpty == false }
        window.layoutIfNeeded()
        return (page, window)
    }

    private func select(_ items: [RegisterItem], in page: TransactionRowsPage) {
        let table = page.table.table
        let lines = IndexSet(
            (0..<table.numberOfRows).filter { line in
                page.table.row(atTableRow: line).map { row in
                    items.contains { $0.id == row.id }
                } ?? false
            })
        table.selectRowIndexes(lines, byExtendingSelection: false)
    }

    @Test func aRowSaysItsAccount() async throws {
        let (page, _) = await open()
        #expect(page.pageTitle == "Transactions" && page.pageSubtitle == "Every account")
        #expect(
            page.table.columns.map(\.id)
                == ["cleared", "date", "payee", "category", "amount", "account", "agent"])
        let item = try #require(page.table.rows.loaded.first)
        let account = try #require(page.table.columnsByID["account"]?.cell(item).text)
        #expect(session.accounts.contains { $0.name == account })
        #expect(page.spoken(item) == "\(item.spoken), in \(account)")
    }

    /// Every change in Purser brings new lists of accounts, and with them other names.
    @Test func aNewContextRewritesTheRowsAndMakesNone() async throws {
        let (page, window) = await open()
        defer { window.close() }
        let before = page.table.rows.loaded
        let versions = before.map(\.writingVersion)
        #expect(Set(before.compactMap(\.row.accountPath)).count > 1)
        page.model?.onContext?()
        #expect(zip(page.table.rows.loaded, before).allSatisfy { $0 === $1 })
        #expect(zip(before, versions).allSatisfy { $0.writingVersion == $1 + 1 })
        for item in before {
            #expect(item.context.accountPath == item.row.accountPath)
        }
    }

    /// The smallest window leaves the page 620 points beside the sidebar.
    @Test func theSmallestWindowShowsEveryColumn() async throws {
        let (page, window) = await open(width: 620)
        page.table.scrollView.scrollerStyle = .legacy
        window.layoutIfNeeded()
        let table = page.table.table
        #expect(table.frame.width <= page.table.scrollView.contentSize.width)
        for (name, least) in [("payee", 76.0), ("account", 60), ("category", 60)] {
            let column = try #require(table.tableColumn(withIdentifier: .init(name)))
            #expect(column.width >= least, "\(name) \(column.width)")
        }
    }

    @Test func aFilterMakesRoomForItsToken() async throws {
        let (page, window) = await open()
        func height() -> CGFloat {
            window.layoutIfNeeded()
            return page.view.bounds.height - page.table.view.frame.height
        }
        #expect(height() < 5)
        page.model?.filters.category = "expenses.food"
        await wait("a line of tokens") { height() > 25 }
        let model = try #require(page.model)
        let options = model.filterOptions(today: session.today)
        let filter = model.pageFilter
        #expect(
            filter.tokens(options).map { filter.words($0, options, session.values) }
                == ["Category: Food & drink"])
        var other = filter
        other.choices["account"] = session.accounts.first { $0.name == "Savings" }?.id
        other.choices["category"] = nil
        model.pageFilter = other
        #expect(page.pageSubtitle == "Savings")
        model.clearFilters()
        await wait("no line") { height() < 5 }
    }

    @Test func theStateNamesNothingAnybodyLookedFor() async throws {
        let filters = TransactionFilters(
            rows: RegisterFilters(search: "coffee"), category: "expenses",
            payee: "Contoso Coffee")
        let (page, _) = await open(filters)
        page.model?.filters.rows.showsVoided = true
        let state = try #require(page.saveState())
        #expect(!String(decoding: state, as: UTF8.self).lowercased().contains("contoso"))
        // The window still knows the link, and what the field held.
        let (again, _) = await open(filters, state: state)
        #expect(again.model?.filters == page.model?.filters)
        // After a restart it does not.
        let (later, _) = await open(state: state)
        #expect(later.model?.filters.payee == nil && later.model?.filters.category == "expenses")
        #expect(later.model?.filters.rows.showsVoided == true)
    }

    @Test func nothingMatchingOffersTheSuggestion() async throws {
        let (page, _) = await open()
        page.search("cofee")
        await wait("the suggestion") {
            page.table.emptyMessage == "No transactions match. Did you mean “coffee”?"
        }
        navigator.search(for: "coffee")
        await wait("its rows") { page.table.rows.loaded.isEmpty == false }
        #expect(page.canPerform(.findNext))
        page.perform(.findNext)
        #expect(page.selectedRows.count == 1)
    }

    @Test func commandsActOnTheSelection() async throws {
        let (page, _) = await open()
        #expect(!page.canPerform(.openInRegister) && !page.canPerform(.category))
        await wait("whether the AI is set up") { page.model?.asker.isConfigured == true }
        let rows = page.table.rows.loaded
        let posted = rows.filter { $0.row.status == "posted" }
        select(Array(posted.prefix(2)), in: page)
        #expect(page.selectedRows.count == 2)
        #expect(page.canPerform(.category) && page.canPerform(.sendToAI))
        #expect(!page.canPerform(.openInRegister) && !page.canPerform(.showHistory))
        #expect(page.agentAnchors.count == 2)
        #expect(page.agentAnchors[0].anchor["account_id"] != nil)
        // One that the bank has not sent has no category to change here.
        if let waiting = rows.first(where: { $0.row.status == "expected" }) {
            select([posted[0], waiting], in: page)
            #expect(!page.canPerform(.category))
        }
        page.openInRegister(posted[0])
        let account = try #require(page.parts?.accounts.account(of: posted[0].row)?.id)
        #expect(navigator.went.last == .account(account, transaction: posted[0].id))
        let titles = try #require(page.menu(for: [posted[0]])).items.map(\.title)
        #expect(Set(titles.filter { !$0.isEmpty }).count == titles.count { !$0.isEmpty })
        for title in ["Edit", "Category…", "Open in Register", "Show History"] {
            #expect(titles.contains(title), "\(title)")
        }
        let several = try #require(page.menu(for: Array(posted.prefix(2)))).items.map(\.title)
        #expect(several.prefix(2) == ["Category…", "Send to AI for Categorization"])
        #expect(!several.contains("Edit"))
    }

    @Test func anAnswerOfTheAIIsUnderItsRow() async throws {
        let (page, _) = await open()
        await wait("whether the AI is set up") { page.model?.asker.isConfigured == true }
        let item = try #require(page.table.rows.loaded.first { $0.row.status == "posted" })
        #expect(page.table.linesPerRow == 1)
        page.sendToAI([item])
        await wait("the answer") {
            page.table.rows.loaded.contains { page.spoken($0).contains("AI chose ") }
        }
        await wait("a second line") { page.table.linesPerRow == 2 }
        page.model?.asker.forget()
        await wait("one line again") { page.table.linesPerRow == 1 }
        try await page.parts?.changes.change(
            [item.id], category: try #require(item.row.categoryPath))
    }

    @Test func aSelectionShowsOnlyItsRows() async throws {
        let (all, _) = await open()
        let ids = [4, 1].compactMap { all.table.rows[$0]?.id }
        let page = SelectionPage(
            route: .selection(TransactionSelection(ids: ids, note: "Two to look at")),
            context: PageContext(session: session, navigator: navigator))
        let window = show(page, width: 900)
        await wait("its rows") { page.table.rows.loaded.map(\.id) == ids }
        window.layoutIfNeeded()
        #expect(page.pageTitle == "Selected transactions")
        await wait("the note") {
            window.layoutIfNeeded()
            return page.view.bounds.height - page.table.view.frame.height > 25
        }
        let none = SelectionPage(
            route: .selection(TransactionSelection(ids: [])),
            context: PageContext(session: session, navigator: navigator))
        _ = show(none, width: 900)
        await wait("why there are none") {
            none.table.emptyMessage == "This link names no transactions."
        }
    }
}
