import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// A loan's and a property's page in a window that is never put on the screen, in the household that
/// has every kind of them.
@MainActor @Suite(.serialized) struct LoanPropertyPageTests {
    private final class Window: Navigator {
        var went: [Route] = []
        var searched: [String] = []
        func go(_ route: Route) { went.append(route) }
        func openInNewWindow(_ route: Route) {}
        func openInNewTab(_ route: Route) {}
        func search(for text: String) { searched.append(text) }
        func pageChanged() {}
    }

    private let session = AppSession(household: SyntheticBackend(rows: 60, scene: .loans))
    private let navigator = Window()

    init() async {
        session.start()
        await wait("the session") {
            session.today != nil && !session.accounts.isEmpty && session.person != nil
        }
        AccountFacts.of(session).start()
        await wait("the accounts") { AccountFacts.of(session).account(number("Mortgage")) != nil }
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        #expect(await happens(isTrue), what)
    }

    private func number(_ name: String) -> String {
        session.accounts.first { $0.name == name }?.id ?? ""
    }

    private func open(
        _ name: String, size: NSSize = NSSize(width: 1000, height: 800)
    ) async throws -> (AccountPage, NSWindow) {
        let page = AccountPage(
            route: .account(number(name), transaction: nil),
            context: PageContext(session: session, navigator: navigator))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = page
        window.setContentSize(size)
        window.layoutIfNeeded()
        await wait("the account") { page.model?.account != nil }
        return (page, window)
    }

    /// The header's height once it no longer changes.
    private func settled(_ page: AccountPage, _ window: NSWindow) async -> CGFloat {
        var last: CGFloat = -1
        _ = await happens {
            window.layoutIfNeeded()
            let now = page.view.bounds.height - page.table.view.frame.height
            defer { last = now }
            return now == last && now > 150
        }
        return last
    }

    // MARK: The page

    @Test func aLoanWithTermsHasItsPayoffInPlaceOfTheBalanceChart() async throws {
        Spoken.start()
        let (page, window) = try await open("Mortgage")
        await wait("its own chart") { page.layout.hasOwnChart }
        #expect(page.canPerform(.toggleBalanceChart))
        #expect(!page.canPerform(.showEstimateDetails))
        let open = await settled(page, window)
        page.perform(.toggleBalanceChart)
        #expect(page.commandTitle(.toggleBalanceChart) == "Show Balance Chart")
        await wait("it is folded") {
            window.layoutIfNeeded()
            return page.view.bounds.height - page.table.view.frame.height < open - 100
        }
        // Only the chart is folded: what the ways come to, and what can be tried, are figures.
        await wait("the figures without the chart") {
            let named = Set(Spoken.all(in: page.view).map(\.label))
            return named.contains("Payoff comparison") && named.contains("Extra each payment")
                && !named.contains("Balance lines")
        }
    }

    @Test func otherAccountsKeepTheBalanceChart() async throws {
        for name in ["Family Loan", "Home", "Example Car"] {
            let (page, window) = try await open(name)
            _ = await settled(page, window)
            await wait("\(name) shows it") { !page.layout.hasOwnChart }
        }
    }

    /// Whatever the header has to say, the register keeps its rows, and the window its size.
    @Test(arguments: ["Mortgage", "Example Credit Line", "Home", "Example Car"])
    func theRegisterKeepsItsRoomInTheSmallestWindow(_ name: String) async throws {
        let size = NSSize(width: 620, height: 500)
        let (page, window) = try await open(name, size: size)
        _ = await settled(page, window)
        #expect(page.table.view.frame.height >= 180, "\(page.table.view.frame.height)")
        #expect(page.view.frame.size == size, "\(page.view.frame.size)")
    }

    @Test func aMonthOfThePayoffOpensInTheRegister() async throws {
        let (page, _) = try await open("Mortgage")
        page.model?.filters.view = .upcoming
        page.model?.filters.search = "interest"
        page.openMonth(of: try #require(LedgerDay("2026-02-10")))
        let filters = try #require(page.model?.filters)
        #expect(filters.view == .all)
        #expect(filters.dates.start?.iso == "2026-02-01" && filters.dates.end?.iso == "2026-02-28")
        #expect(navigator.searched == [""])
    }

    // MARK: Commands

    private func commands(_ name: String, _ window: NSWindow?) -> LoanPropertyCommands {
        LoanPropertyCommands(session: session, window: window, account: number(name))
    }

    @Test func eachTypeHasItsOwnCommands() {
        let window = NSWindow()
        window.isReleasedWhenClosed = false
        func offered(_ name: String) -> [CommandID] {
            (LoanPropertyCommands.loan + LoanPropertyCommands.property)
                .filter(commands(name, window).canPerform)
        }
        #expect(offered("Mortgage") == LoanPropertyCommands.loan)
        #expect(offered("Family Loan") == LoanPropertyCommands.loan)
        #expect(offered("Home") == LoanPropertyCommands.property)
        #expect(offered("Everyday Checking").isEmpty)
        #expect(!commands("Mortgage", nil).canPerform(.recordBalance))
    }

    /// A register's usual amounts are shorter than what a home or a loan is worth.
    @Test func everyAmountOfAPropertysRegisterIsWhole() async throws {
        func amounts(_ page: AccountPage, _ window: NSWindow) async -> NSTableColumn? {
            await wait("the rows") {
                page.table.table.numberOfRows > 1 && page.table.rows.isComplete
            }
            page.currentView = "all"
            window.layoutIfNeeded()
            page.table.table.layoutSubtreeIfNeeded()
            return page.table.table.tableColumn(withIdentifier: .init("amount"))
        }
        func cut(_ page: AccountPage) -> [String] {
            let table = page.table.table
            let column = table.column(withIdentifier: .init("amount"))
            return (0..<table.numberOfRows).compactMap { row in
                let cell = table.view(atColumn: column, row: row, makeIfNecessary: true)
                cell?.layoutSubtreeIfNeeded()
                return cell?.subviews.compactMap { $0 as? TableLabel }
                    .first { !$0.isHidden && $0.frame.width < $0.intrinsicContentSize.width }?
                    .string
            }
        }
        for size in [NSSize(width: 1000, height: 800), NSSize(width: 620, height: 500)] {
            session.preferences.removeObject(forKey: TableLayout.key("register.\(number("Home"))"))
            let (page, window) = try await open("Home", size: size)
            let column = try #require(await amounts(page, window))
            #expect(cut(page).isEmpty, "\(size)")
            #expect(column.width > 96 && column.width <= 140)
            #expect(
                page.table.table.frame.width <= page.table.scrollView.contentSize.width + 0.5,
                "every column is still in sight: \(size)")
        }
        // A width of the person's own stays, however long the amounts are.
        let (page, window) = try await open("Home")
        try #require(await amounts(page, window)).width = 80
        let (again, next) = try await open("Home")
        #expect(try #require(await amounts(again, next)).width == 80)
    }

    @Test(arguments: ["Mortgage", "Example Credit Line", "Family Loan"])
    /// Under a toolbar the smallest window has 508 points for a sheet.
    func theTermsFitTheSmallestWindow(_ name: String) async throws {
        let window = MainWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 508), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        commands(name, window).perform(.loanTerms)
        await wait("the sheet") { window.attachedSheet != nil }
        let sheet = try #require(window.attachedSheet)
        sheet.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(150))
        sheet.layoutIfNeeded()
        let size = sheet.contentView?.fittingSize ?? .zero
        #expect(size.width >= 380 && size.width <= 860 && size.height <= 508, "\(size)")
        // With scroll bars that always show, there is one only where there is more to see.
        func scrollView(in view: NSView) -> NSScrollView? {
            view as? NSScrollView ?? view.subviews.lazy.compactMap(scrollView).first
        }
        let fields = try #require(sheet.contentView.flatMap(scrollView))
        let isCut = (fields.documentView?.frame.height ?? 0) > fields.contentSize.height + 1
        #expect(isCut == (name != "Family Loan"), "\(name)")
        #expect(fields.hasVerticalScroller == isCut, "\(name)")
        window.endSheet(sheet)
    }
}
