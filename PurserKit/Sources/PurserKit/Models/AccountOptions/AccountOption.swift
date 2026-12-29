/// What the Account menu can do with an account.
public enum AccountOption: CaseIterable, Sendable {
    case reconcile, rename, type, minimumBalance, creditLimit, statementDay, kind, holdings
    case securedBy, startingBalance, feed, mergeSplitEntries, addFavorite, removeFavorite
    case hide, unhide, close, reopen
}

extension AccountSettings {
    /// What applies to this account. The server refuses the rest, and the menu dims it.
    public func offers(_ option: AccountOption, isAdministrator: Bool) -> Bool {
        switch option {
        // A favorite is about the lists, not the account's books: a closed one has it too.
        case .addFavorite: return !isFavorite
        case .removeFavorite: return isFavorite
        default: break
        }
        // A closed account takes no other change until it is opened again.
        if isClosed { return option == .reopen }
        return switch option {
        // A loan and a property have their own form: they are valued, not reconciled.
        // Of a brokerage it is the cash, and only where the holdings are entered in Purser.
        case .reconcile: clears || isBrokerage && holdingsSource == "manual"
        case .rename, .mergeSplitEntries, .close: true
        case .type, .minimumBalance: isEveryday
        case .creditLimit, .statementDay: isCard
        case .kind: isBrokerage
        case .holdings: isBrokerage && (isAdministrator || holdingsSource == "feed")
        case .securedBy: type == "loan"
        case .startingBalance: hasFeed && clears
        case .feed: hasFeed && isAdministrator
        case .hide: !isHidden
        case .unhide: isHidden
        case .reopen, .addFavorite, .removeFavorite: false
        }
    }
}
