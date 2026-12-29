import Foundation
import PurserAPI

/// One account as the sidebar and the pages' pop-ups name it.
public struct AccountSummary: Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    /// The server's code: `checking`, `credit_card`, …
    public let type: String
    /// Nil when the server sent none, or one this app cannot read.
    public let balance: Money?
    public let currency: String
    /// Which part of Investments a brokerage account is under: `brokerage`, `retirement`, `other`.
    public let investmentGroup: String?
    public let isFavorite: Bool
    /// The bank connection that feeds it. Nil for one that is entered by hand.
    public let connection: String?

    public init(
        id: String, name: String, type: String, balance: Money?, currency: String = "USD",
        investmentGroup: String? = nil, isFavorite: Bool = false, connection: String? = nil
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.balance = balance
        self.currency = currency
        self.investmentGroup = investmentGroup
        self.isFavorite = isFavorite
        self.connection = connection
    }

    /// Nil for a hidden or closed account, which the web leaves out too.
    init?(_ account: Components.Schemas.AccountOut) {
        if account.hiddenAt != nil || account.closedAt != nil { return nil }
        self.init(listed: account)
    }

    /// Any account, for a list that can show hidden and closed ones.
    init(listed account: Components.Schemas.AccountOut) {
        self.init(
            id: account.id, name: account.name, type: account._type,
            balance: account.balance.flatMap(Money.init), currency: account.currency,
            investmentGroup: account.investmentGroup?.value2
                ?? account.investmentGroup?.value1?.rawValue,
            isFavorite: account.favoriteAt != nil, connection: account.connectionId)
    }
}

/// The accounts of one group with their total, as the web's sidebar groups them (`groupAccounts`).
public struct GroupedAccounts: Hashable, Sendable, Identifiable {
    /// Accounts that are added up together.
    public struct Part: Hashable, Sendable, Identifiable {
        public let id: String
        public let name: String
        public let accounts: [AccountSummary]
        public let total: Total
    }

    public enum Total: Hashable, Sendable {
        /// Nil when the sum has more digits than are kept.
        case amount(Money?, currency: String)
        /// Dollars and euros added up would be a figure nobody holds.
        case mixedCurrencies
    }

    public let group: AccountGroup
    /// In the order they are shown.
    public let accounts: [AccountSummary]
    public let total: Total
    /// Brokerage, Retirement and Other, when the investment accounts are in more than one of them.
    public let parts: [Part]

    public var id: String { group.id }

    /// Every account is in exactly one group; empty groups are left out. Favorites come first in
    /// their group, by name, then the rest in the server's order.
    public static func list(_ accounts: [AccountSummary]) -> [GroupedAccounts] {
        let favorites = accounts.filter(\.isFavorite).sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        let ordered = favorites + accounts.filter { !$0.isFavorite }
        return (AccountGroup.all + [.other]).compactMap { group in
            let members = ordered.filter { AccountGroup.of($0.type) == group }
            if members.isEmpty { return nil }
            let parts = group.id == "investments" ? investmentParts(members) : []
            return GroupedAccounts(
                group: group, accounts: parts.isEmpty ? members : parts.flatMap(\.accounts),
                total: total(members), parts: parts)
        }
    }

    private static func investmentParts(_ members: [AccountSummary]) -> [Part] {
        let parts = ChoiceKind.investmentGroup.words.compactMap { code, words -> Part? in
            let own = members.filter { ($0.investmentGroup ?? "brokerage") == code }
            return own.isEmpty ? nil : Part(id: code, name: words, accounts: own, total: total(own))
        }
        return parts.count > 1 ? parts : []
    }

    /// The exact sum. An account without a balance adds nothing.
    static func total(_ accounts: [AccountSummary]) -> Total {
        let currencies = Set(
            accounts.map { $0.currency.trimmingCharacters(in: .whitespaces).uppercased() })
        guard currencies.count <= 1 else { return .mixedCurrencies }
        return .amount(
            .sum(accounts.compactMap(\.balance)), currency: currencies.first ?? "USD")
    }
}
