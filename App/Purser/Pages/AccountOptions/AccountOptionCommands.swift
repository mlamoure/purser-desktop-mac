import AppKit
import PurserKit
import SwiftUI

/// The Account menu's options on one account: the one a window shows, a selected row, or the row
/// that a menu was opened on.
@MainActor struct AccountOptionCommands {
    let session: AppSession
    let window: NSWindow?
    /// Nil without an account in view.
    let account: String?

    private var facts: AccountFacts { .of(session) }

    /// In the menu's order, in its groups.
    static let groups: [[CommandID]] = [
        [.reconcile], LoanPropertyCommands.loan, LoanPropertyCommands.property,
        [
            .renameAccount, .accountType, .minimumBalance, .creditLimit, .statementDay,
            .kindAndTaxType, .holdingsSettings, .securedBy, .startingBalance, .feedSettings,
        ],
        [.mergeSplitEntries], [.favoriteAccount, .hideAccount, .closeAccount],
    ]

    /// Add to Favorites, Hide and Close stand for their opposites on an account that is a favorite,
    /// hidden or closed.
    private func option(_ command: CommandID) -> AccountOption? {
        let known = account.flatMap(facts.account)
        return switch command {
        case .reconcile: .reconcile
        case .renameAccount: .rename
        case .accountType: .type
        case .minimumBalance: .minimumBalance
        case .creditLimit: .creditLimit
        case .statementDay: .statementDay
        case .kindAndTaxType: .kind
        case .holdingsSettings: .holdings
        case .securedBy: .securedBy
        case .startingBalance: .startingBalance
        case .feedSettings: .feed
        case .mergeSplitEntries: .mergeSplitEntries
        case .favoriteAccount: known?.isFavorite == true ? .removeFavorite : .addFavorite
        case .hideAccount: known?.isHidden == true ? .unhide : .hide
        case .closeAccount: known?.isClosed == true ? .reopen : .close
        default: nil
        }
    }

    /// A loan and a property are valued, with commands of their own.
    private var valued: LoanPropertyCommands {
        LoanPropertyCommands(session: session, window: window, account: account)
    }

    func canPerform(_ command: CommandID) -> Bool {
        if LoanPropertyCommands.has(command) { return valued.canPerform(command) }
        // The household's day comes with the first reads, and the Mac's may be another.
        guard let account, window != nil, session.today != nil, let option = option(command)
        else { return false }
        return facts.offers(option, on: account)
    }

    func commandTitle(_ command: CommandID) -> String? {
        switch option(command) {
        case .removeFavorite: "Remove from Favorites"
        case .unhide: "Unhide Account"
        case .reopen: "Reopen Account…"
        default: nil
        }
    }

    /// The options that apply, for a menu that opens on the account.
    func menuItems() -> [NSMenuItem] {
        Self.groups.map { group in
            group.filter(canPerform).map { command in
                let title =
                    commandTitle(command) ?? CommandTable.commands[command]?.title
                    ?? command.rawValue
                let item = ActionItem(title) { perform(command) }
                item.identifier = NSUserInterfaceItemIdentifier(command.rawValue)
                return item
            }
        }
        .filter { !$0.isEmpty }
        .reduce(into: []) { items, group in
            if !items.isEmpty { items.append(.separator()) }
            items += group
        }
    }

    func perform(_ command: CommandID) {
        if LoanPropertyCommands.has(command) { return valued.perform(command) }
        guard canPerform(command), let window, let account, let option = option(command),
            let writer = AccountWriter(account: account, session: session)
        else { return }
        facts.say(nil, of: account)
        Task {
            await AccountOptionSheets(session: session, writer: writer).open(option, in: window)
        }
    }
}

extension AttentionSheets {
    /// Review… on split entries that may be one bank row, with that combination ticked.
    static func review(
        _ account: String, _ row: String, _ entries: [(transaction: String, line: Int)],
        _ session: AppSession, _ window: NSWindow
    ) {
        guard let writer = AccountWriter(account: account, session: session) else { return }
        Task {
            await AccountOptionSheets(session: session, writer: writer).open(
                .mergeSplitEntries, in: window, row: row, entries: entries)
        }
    }
}
