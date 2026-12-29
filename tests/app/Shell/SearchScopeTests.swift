import AppKit
import Testing

@testable import PurserKit

/// A search that goes from an account to every account and back, and Go To…, in a window that is
/// never put on the screen.
@MainActor @Suite(.serialized) struct SearchScopeTests {
    private let session: AppSession
    private let windows: MainWindows

    init() async throws {
        session = AppSession(
            connect: ConnectFlow(store: MemoryStore(), openURL: { _ in }),
            synthetic: SyntheticBackend(rows: 200))
        session.start()
        windows = MainWindows(session: session, start: nil)
        await wait("the session") { !session.accounts.isEmpty && session.today != nil }
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        #expect(await happens(isTrue), what)
    }

    private func account() throws -> Route {
        .account(
            try #require(session.accounts.first { $0.name == "Everyday Checking" }?.id),
            transaction: nil)
    }

    private func make(_ route: Route) -> MainWindowController {
        MainWindowController(session: session, windows: windows, state: WindowState(route))
    }

    private func type(_ text: String, in window: MainWindowController) {
        window.toolbar.searchText = text
        window.searched(text)
    }

    @Test func theTextGoesToEveryAccountAndBack() async throws {
        let account = try account()
        let window = make(account)
        #expect(window.scopeBar.isHidden)
        type("coffee", in: window)
        #expect(!window.scopeBar.isHidden)
        window.search(everyAccount: true)
        let page = try #require(window.page as? TransactionsPage)
        #expect(page.model?.filters.rows.search == "coffee")
        #expect(window.toolbar.searchText == "coffee" && !window.scopeBar.isHidden)
        type("contoso", in: window)
        window.search(everyAccount: false)
        #expect(window.route == account && window.toolbar.searchText == "contoso")
        // Forward is the same search as it was left.
        window.perform(.goForward)
        #expect(window.page === page && window.toolbar.searchText == "contoso")
        type("", in: window)
        #expect(window.scopeBar.isHidden)
    }

    @Test func searchEveryAccountTakesTheTextWithIt() throws {
        let window = make(try account())
        type("fuel", in: window)
        window.perform(.searchEveryAccount)
        #expect(window.route.kind == .transactions && window.toolbar.searchText == "fuel")
        // From another page there is no account to go back to.
        window.go(.bills)
        window.perform(.searchEveryAccount)
        #expect(window.route == .transactions && window.scopeBar.isHidden)
    }

    @Test func backReturnsToTheSearch() async throws {
        let filters = TransactionFilters(
            rows: RegisterFilters(search: "coffee"), payee: "Contoso Coffee")
        let window = make(.overview)
        window.go(.transactionsMatching(filters))
        window.go(.spending)
        window.go(.budgets)
        // Two pages away it is made anew, from what the window remembers.
        window.perform(.goBack)
        window.perform(.goBack)
        let page = try #require(window.page as? TransactionsPage)
        #expect(page.model?.filters == filters && window.toolbar.searchText == "coffee")
    }

    @Test func aSearchOnALinksRowsIsOfEveryAccount() throws {
        let window = make(.selection(TransactionSelection(ids: ["a"])))
        type("c", in: window)
        #expect(window.route.kind == .transactions && window.toolbar.searchText == "c")
        window.perform(.goBack)
        #expect(window.route.kind == .selection && window.toolbar.searchText.isEmpty)
    }

    // MARK: Go To…

    @Test func goToOpensWhatIsChosen() async throws {
        let account = try account()
        let window = make(.overview)
        window.go(.bills)
        window.go(.budgets)
        #expect(window.canPerform(.goTo))
        window.perform(.goTo)
        let panel = try #require(window.goToPanel)
        let list = try #require(panel.contentViewController as? GoToList)
        #expect(list.model.places.map(\.name) == ["Bills & income", "Overview"])
        list.field.stringValue = "everyday"
        list.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        #expect(list.model.chosenPlace?.route == account)
        await wait("the list") { list.table.numberOfRows == list.model.places.count }
        let cell = list.table.view(atColumn: 0, row: 0, makeIfNecessary: true)
        #expect(cell?.accessibilityLabel() == "Everyday Checking, Account")
        #expect(
            list.control(
                list.field, textView: NSTextView(),
                doCommandBy: #selector(NSResponder.insertNewline)))
        #expect(window.route == account && panel.parent == nil)
    }

    @Test func arrowsMoveAndEscapeCloses() async throws {
        let window = make(.overview)
        window.perform(.goTo)
        let panel = try #require(window.goToPanel)
        let list = try #require(panel.contentViewController as? GoToList)
        #expect(list.model.places.map(\.route) == Route.pages)
        func press(_ command: Selector) {
            _ = list.control(list.field, textView: NSTextView(), doCommandBy: command)
        }
        press(#selector(NSResponder.moveDown))
        press(#selector(NSResponder.moveDown))
        press(#selector(NSResponder.moveUp))
        #expect(list.table.selectedRow == 1)
        press(#selector(NSResponder.cancelOperation))
        #expect(panel.parent == nil && window.route == .overview)
    }
}
