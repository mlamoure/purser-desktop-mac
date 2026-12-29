import AppKit
import Testing

@testable import PurserKit

/// The Accounts page in a window that is never put on the screen, on synthetic data.
@MainActor @Suite(.serialized) struct AccountsPageTests {
    private let session: AppSession
    private let windows: MainWindows
    private let window: MainWindowController

    init() async throws {
        session = AppSession(
            options: LaunchOptions(environment: [
                "PURSER_SYNTHETIC": "1", "PURSER_SYNTHETIC_ROWS": "20",
            ]), openURL: { _ in })
        session.preferences.removeObject(forKey: "AccountsFolded")
        session.start()
        windows = MainWindows(session: session, start: nil)
        window = MainWindowController(
            session: session, windows: windows, state: WindowState(.overview), start: nil)
        await wait("signed in") {
            session.stage == .signedIn && session.sync?.hasReadConnections == true
                && session.accounts.count == 9
        }
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        #expect(await happens(isTrue), what)
    }

    /// The page with its first rows.
    private func open(rows: Int = 9) async throws -> AccountsPage {
        window.go(.accounts)
        let page = try #require(window.page as? AccountsPage)
        page.view.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        page.view.layoutSubtreeIfNeeded()
        await wait("the accounts are listed") { page.table.rowCount == rows }
        return page
    }

    private func names(_ page: AccountsPage) -> [String] {
        (0..<page.table.table.numberOfRows).compactMap { page.table.row(atTableRow: $0)?.name }
    }

    private func select(_ name: String, in page: AccountsPage) throws {
        let id = try #require(session.accounts.first { $0.name == name }?.id)
        page.table.select(id, scroll: false)
    }

    @Test func itListsTheSidebarsAccountsWithTheirTotals() async throws {
        let page = try await open()
        let listed = names(page)
        for account in session.accounts { #expect(listed.contains(account.name)) }
        let groups = GroupedAccounts.list(session.accounts)
        for group in groups { #expect(listed.contains(group.group.name)) }
        let csv = page.table.columns.first { $0.id == "balance" }
        let row = (0..<page.table.table.numberOfRows)
            .compactMap { page.table.row(atTableRow: $0) }
            .first { $0.name == "Joint Checking" }
        let account = session.accounts.first { $0.name == "Joint Checking" }
        #expect(
            try csv?.cell(#require(row)).text
                == session.values.money(account?.balance, currency: "USD"))
        #expect(page.table.statusLine.text.hasPrefix("9 accounts"))
    }

    @Test func anAccountThatChangedSaysWhatItWas() async throws {
        let page = try await open()
        let id = try #require(session.accounts.first { $0.name == "Joint Checking" }?.id)
        let client = try #require(session.client)
        _ = try await client.write(.json("PATCH", "/accounts/\(id)", ["name": "Shared Checking"]))
        session.reads?.refresh("/accounts")
        func line() -> AccountLine? {
            (0..<page.table.table.numberOfRows).compactMap { page.table.row(atTableRow: $0) }
                .first { $0.account?.id == id }
        }
        let column = try #require(page.table.columns.first { $0.id == "name" })
        await wait("the old name") {
            line().flatMap { column.cell($0).help } == "was Joint Checking"
        }
        #expect(try page.table.spoken?(#require(line())).hasSuffix("was Joint Checking") == true)
        await wait("it goes with the glow") { line().map { column.cell($0).help == nil } == true }
    }

    @Test func aNarrowWindowKeepsTheNames() async throws {
        session.preferences.removeObject(forKey: "table.accounts")
        let page = try await open()
        // What the smallest window leaves beside the sidebar.
        page.view.setFrameSize(NSSize(width: 622, height: 500))
        page.view.layoutSubtreeIfNeeded()
        let table = page.table.table
        let widths = Dictionary(
            uniqueKeysWithValues: table.tableColumns.map { ($0.identifier.rawValue, $0.width) })
        #expect(widths["name"]! >= 175 && widths["through"]! >= 100)
        #expect(table.frame.width <= page.table.scrollView.contentSize.width, "\(widths)")
    }

    @Test func aFoldIsRememberedOnThisMac() async throws {
        let page = try await open()
        let before = page.table.table.numberOfRows
        let outline = try #require(page.table.outline)
        outline.collapseItem(outline.item(atRow: 0))
        #expect(outline.numberOfRows < before)
        // A window opened later.
        let other = MainWindowController(
            session: session, windows: windows, state: WindowState(.accounts), start: nil)
        let second = try #require(other.page as? AccountsPage)
        second.view.layoutSubtreeIfNeeded()
        await wait("listed") { second.table.rowCount == 9 }
        #expect(second.table.table.numberOfRows == outline.numberOfRows)
        // A search looks into it, and leaves the fold as it was.
        second.search("joint")
        #expect(names(second).contains("Joint Checking"))
        second.search("")
        #expect(second.table.table.numberOfRows == outline.numberOfRows)
        #expect(AccountFolds(session.preferences).folded.count == 1)
    }

    @Test func hiddenAndClosedAccountsAreListedOnRequest() async throws {
        let page = try await open()
        #expect(!page.isOn(.showHiddenAccounts))
        page.perform(.showHiddenAccounts)
        await wait("the hidden one is listed") { names(page).contains("Old Rewards Card") }
        #expect(!names(page).contains("Holiday Savings"))
        page.perform(.showClosedAccounts)
        await wait("the closed one too") { names(page).contains("Holiday Savings") }
        #expect(page.isOn(.showHiddenAccounts) && page.isOn(.showClosedAccounts))
        #expect(session.accounts.count == 9, "the sidebar stays as it was")

        // The page comes back with its filter and its selection.
        try select("Joint Checking", in: page)
        let saved = try #require(page.saveState())
        page.filters.set(hidden: false, closed: false)
        await wait("both are gone") { page.table.rowCount == 9 }
        let state = WindowState(.accounts)
        let other = MainWindowController(
            session: session, windows: windows, state: state, start: nil)
        let second = try #require(other.page as? AccountsPage)
        second.restoreState(saved)
        await wait("restored") { second.table.rowCount == 11 }
        await wait("selected") { second.selected?.summary.name == "Joint Checking" }
    }

    @Test func syncNowIsForTheSelectedAccountWithABank() async throws {
        let page = try await open()
        #expect(!window.canPerform(.syncNow))
        try select("Joint Checking", in: page)
        #expect(window.canPerform(.syncNow) && page.agentAnchor?.label == "Joint Checking")
        let byHand = try #require(session.accounts.first { $0.connection == nil })
        page.table.select(byHand.id, scroll: false)
        #expect(!window.canPerform(.syncNow))
    }

    @Test func theWindowThatAskedShowsTheResult() async throws {
        _ = try await open()
        let other = MainWindowController(
            session: session, windows: windows, state: WindowState(.overview), start: nil)
        #expect(window.content.syncLine.text.isEmpty)
        for (words, showsLink) in [
            ("3 new transactions · 2 connections synced", false),
            ("No new transactions · 2 connections synced", false),
            ("No new transactions · 1 of 2 connections synced", true),
        ] {
            window.perform(.syncAllAccounts)
            #expect(!window.canPerform(.syncAllAccounts), "a second one waits for the first")
            #expect(window.commandStatus(.syncAllAccounts)?.isRunning == true)
            #expect(window.commandTitle(.syncAllAccounts) == "Syncing…")
            let line = window.content.syncLine
            await wait("the result") { line.text.hasPrefix(words) }
            #expect(line.showsLink == showsLink)
            #expect(other.content.syncLine.text.isEmpty)
        }
        await wait("the requests are used") { !window.canPerform(.syncAllAccounts) }
        #expect(
            window.commandStatus(.syncAllAccounts)?.reason?.hasPrefix(
                "Today's requests are used. Next request available ") == true)
        window.go(.overview)
        await wait("another page says nothing of it") { window.content.syncLine.text.isEmpty }
    }

    @Test func aRowsMenuIsAboutThatRow() async throws {
        let page = try await open()
        let facts = AccountFacts.of(session)
        facts.start()
        let joint = try #require(session.accounts.first { $0.name == "Joint Checking" })
        await wait("what each account offers") { facts.account(joint.id) != nil }
        try select("Joint Checking", in: page)
        let lines = (0..<page.table.table.numberOfRows)
            .compactMap { page.table.row(atTableRow: $0) }
        let menu = try #require(
            page.table.rowMenu?(lines.filter { $0.name == "Joint Checking" }))
        #expect(
            menu.items.filter { !$0.isSeparatorItem }.map(\.title) == [
                "Open", "Open in New Tab", "Open in New Window", "Sync Now",
                "Reconcile…", "Rename…", "Account Type…", "Minimum Balance…",
                "Starting Balance from Bank…", "Bank Feed Settings…", "Match Split Entries…",
                "Add to Favorites", "Hide Account", "Close Account…", "Ask About Selection…",
                "Have Agent Change…",
            ])
        let byHand = try #require(page.table.rowMenu?(lines.filter { $0.name == "Home" }))
        #expect(!byHand.items.contains { $0.title == "Sync Now" })
        #expect(page.table.rowMenu?(lines.filter(\.isHeading)) == nil)
        #expect(page.agentAnchors.map(\.label) == ["Joint Checking"])
    }

    @Test func onlyTheTablesCellSpeaksForARow() async throws {
        let account = try #require(session.accounts.first)
        let name = AccountNameView(ListedAccount(account, isHidden: true), session.values)
        func parts(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(parts) }
        for control in parts(name).compactMap({ $0 as? NSControl }) {
            #expect(control.cell?.isAccessibilityElement() == false, "\(control)")
        }
    }

    @Test func everyTypeAndKindHasASymbol() {
        let names =
            NewAccount.types.map { AccountSymbols.name(type: $0) }
            + ChoiceKind.assetKind.words.map {
                AccountSymbols.name(type: "property", assetKind: $0.code)
            }
        #expect(Set(names).count == names.count, "each has its own")
        for name in names + [AccountSymbols.name(type: "later"), "progress.indicator"] {
            #expect(
                NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil,
                "\(name)")
        }
    }
}
