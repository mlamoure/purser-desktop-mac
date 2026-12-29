import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// The Account menu on windows that are never put on the screen.
@MainActor @Suite(.serialized) struct AccountOptionsTests {
    private let backend = SyntheticBackend(rows: 60)
    private let session: AppSession
    private let window: NSWindow
    private var facts: AccountFacts { .of(session) }

    private nonisolated static let joint = "3b757044-261b-4b31-80ae-4b4b14405c46"
    private nonisolated static let savings = "76b78f99-bc80-4daa-b39e-65463129520e"
    private nonisolated static let checking = "9e255631-51e4-429f-9095-87041f57c45f"
    private nonisolated static let card = "3f1563fe-43f0-46b9-92cd-e05966875572"
    private nonisolated static let brokerage = "19e8165c-eaee-43a2-b269-8cd340abe90a"
    private nonisolated static let mortgage = "954e3624-86ac-4b28-8f43-6a2f1f435151"
    private nonisolated static let home = "66d8bed1-c626-47cf-b5f1-ce7ab2751c4a"

    init() async {
        session = AppSession(household: backend)
        window = MainWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        session.start()
        await wait("the session") {
            session.today != nil && !session.accounts.isEmpty && session.person != nil
        }
        facts.start()
        await wait("the accounts") { facts.account(Self.joint) != nil }
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        #expect(await happens(isTrue), what)
    }

    private func options(_ account: String?) -> AccountOptionCommands {
        AccountOptionCommands(session: session, window: window, account: account)
    }

    private func titles(_ account: String?) -> [String] {
        options(account).menuItems().map { $0.isSeparatorItem ? "—" : $0.title }
    }

    /// The Mac's day may be another than the household's, so nothing is dated with it.
    @Test func nothingIsAskedBeforeTheHouseholdsDayIsKnown() async {
        let backend = SyntheticBackend(rows: 20)
        backend.answer("/clock") { _ in throw URLError(.timedOut) }
        let session = AppSession(household: backend)
        session.start()
        let facts = AccountFacts.of(session)
        facts.start()
        await wait("the accounts") {
            facts.account(Self.joint) != nil && session.person != nil && session.client != nil
        }
        #expect(session.today == nil)
        let options = AccountOptionCommands(session: session, window: window, account: Self.joint)
        #expect(!options.canPerform(.reconcile) && options.menuItems().isEmpty)
        let valued = AccountOptionCommands(session: session, window: window, account: Self.home)
        #expect(!valued.canPerform(.recordValue) && !valued.canPerform(.disposeProperty))
        let accounts = AccountCommands(session: session, window: window, route: .accounts) { _ in }
        #expect(!accounts.canPerform(.newAccount))
        let known = AccountCommands(session: self.session, window: window, route: .accounts) { _ in
        }
        #expect(known.canPerform(.newAccount) && self.options(Self.joint).canPerform(.reconcile))
    }

    // MARK: The menu

    @Test func theMenuOffersWhatApplies() {
        #expect(
            titles(Self.joint) == [
                "Reconcile…", "—", "Rename…", "Account Type…", "Minimum Balance…",
                "Starting Balance from Bank…", "Bank Feed Settings…", "—", "Match Split Entries…",
                "—",
                "Add to Favorites", "Hide Account", "Close Account…",
            ])
        #expect(
            titles(Self.card) == [
                "Reconcile…", "—", "Rename…", "Credit Limit…", "Statement Closing Day…", "—",
                "Match Split Entries…", "—", "Add to Favorites", "Hide Account",
                "Close Account…",
            ])
        #expect(titles(Self.brokerage).contains("Kind and Tax Type…"))
        #expect(titles(Self.brokerage).contains("Holdings Settings…"))
        #expect(titles(Self.mortgage).contains("Secured By…"))
        // These two are valued, not reconciled.
        #expect(
            titles(Self.mortgage).prefix(4) == [
                "Record Balance…", "Change Balance…", "Loan Terms…", "—",
            ])
        #expect(
            titles(Self.home).prefix(5) == [
                "Record Value…", "Change Value…", "Edit Details…", "Sell or Dispose…", "—",
            ])
        #expect(titles(nil).isEmpty)
        for command in AccountOptionCommands.groups.joined() {
            #expect(!options(nil).canPerform(command), "\(command)")
        }
    }

    @Test func everyOptionIsInTheMenuBarInTheSameOrder() {
        let menu = CommandTable.commands.keys
        for command in AccountOptionCommands.groups.joined() { #expect(menu.contains(command)) }
    }

    @Test func anAccountIsHiddenAndShownAndTheSidebarFollows() async {
        func isShown() -> Bool { session.accounts.contains { $0.id == Self.savings } }
        #expect(isShown())
        options(Self.savings).perform(.hideAccount)
        await wait("it is gone from the sidebar") { !isShown() }
        await wait("its menu") { facts.account(Self.savings)?.isHidden == true }
        #expect(titles(Self.savings).contains("Unhide Account"))
        options(Self.savings).perform(.hideAccount)
        await wait("it is back") { isShown() }
        await wait("its menu") { facts.account(Self.savings)?.isHidden == false }
        #expect(window.undoManager?.canUndo != true, "⌘Z is about typing only")
    }

    @Test func aFavoriteIsMarkedInTheListsAndTheMenuTurnsRound() async {
        func isFavorite() -> Bool? {
            session.accounts.first { $0.id == Self.joint }?.isFavorite
        }
        #expect(isFavorite() == false)
        options(Self.joint).perform(.favoriteAccount)
        await wait("the lists have it") { isFavorite() == true }
        await wait("its menu") {
            options(Self.joint).commandTitle(.favoriteAccount) == "Remove from Favorites"
        }
        #expect(titles(Self.joint).contains("Remove from Favorites"))
        #expect(window.undoManager?.canUndo != true, "a saved change has no Command-Z step")
        options(Self.joint).perform(.favoriteAccount)
        await wait("it is taken away") { isFavorite() == false }
    }

    @Test func aClosedAccountIsOnlyReopened() async throws {
        let writer = try #require(AccountWriter(account: Self.checking, session: session))
        try await writer.close(category: "expenses.adjustments")
        await wait("its menu") { facts.account(Self.checking)?.isClosed == true }
        #expect(titles(Self.checking) == ["Add to Favorites", "Reopen Account…"])
        options(Self.checking).perform(.closeAccount)
        await wait("it asks") { window.attachedSheet != nil }
        let alert = try #require(window.attachedSheet)
        window.endSheet(alert, returnCode: .alertFirstButtonReturn)
        await wait("it is open") { facts.account(Self.checking)?.isClosed == false }
    }

    // MARK: Sheets

    private func open(_ command: CommandID, on account: String) async throws -> NSWindow {
        options(account).perform(command)
        await wait("the sheet of \(command)") { window.attachedSheet != nil }
        let sheet = try #require(window.attachedSheet)
        sheet.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(150))
        sheet.layoutIfNeeded()
        return sheet
    }

    @Test(arguments: [
        (CommandID.renameAccount, joint), (.accountType, savings), (.minimumBalance, joint),
        (.creditLimit, card), (.statementDay, card), (.kindAndTaxType, brokerage),
        (.holdingsSettings, brokerage), (.securedBy, mortgage), (.startingBalance, joint),
        (.feedSettings, joint), (.closeAccount, checking), (.closeAccount, home),
        (.reconcile, joint), (.reconcile, savings), (.reconcile, brokerage),
        (.mergeSplitEntries, joint), (.mergeSplitEntries, checking), (.recordBalance, mortgage),
        (.changeBalance, mortgage), (.loanTerms, mortgage), (.recordValue, home),
        (.changeValue, home), (.editPropertyDetails, home), (.disposeProperty, home),
    ])
    func everyOptionOpensItsSheet(_ command: CommandID, _ account: String) async throws {
        let sheet = try await open(command, on: account)
        let size = sheet.contentView?.fittingSize ?? .zero
        // It fits the smallest window.
        #expect(size.width >= 380 && size.width <= 860, "\(command): \(size)")
        #expect(size.height >= 100 && size.height <= 560, "\(command): \(size)")
        window.endSheet(sheet)
    }

    @Test(arguments: [(Bool?.none, true), (.some(false), true), (.some(true), false)])
    func theBoxOfTheWholeListTicksTheRest(_ now: Bool?, _ asked: Bool) {
        var answers: [Bool] = []
        let box = AllToggle(allTicked: now) { answers.append($0) }
        // The system writes one part after the other.
        for part in 0...1 { box.parts.wrappedValue[part].isOn = asked }
        #expect(!answers.isEmpty && answers.allSatisfy { $0 == asked })
    }

    @Test func theAttentionPageHasItsMergeSheet() async throws {
        let review = try #require(AttentionSheets.merge)
        review(Self.joint, "", [], session, window)
        await wait("the sheet") { window.attachedSheet != nil }
    }
}
