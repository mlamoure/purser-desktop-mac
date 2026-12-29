import Foundation
import PurserAPI

/// An account as the Accounts page lists it: also a hidden or a closed one.
public struct ListedAccount: Hashable, Sendable, Identifiable {
    public let summary: AccountSummary
    public let path: String
    /// What a hand-valued asset is: `house`, `car`, …
    public let assetKind: String?
    /// The code of the service that brings its transactions. Nil when they are entered by hand.
    public let provider: String?
    public let isHidden: Bool
    public let isClosed: Bool

    public var id: String { summary.id }

    public init(
        _ summary: AccountSummary, path: String = "", assetKind: String? = nil,
        provider: String? = nil, isHidden: Bool = false, isClosed: Bool = false
    ) {
        self.summary = summary
        self.path = path
        self.assetKind = assetKind
        self.provider = provider
        self.isHidden = isHidden
        self.isClosed = isClosed
    }

    init(_ account: Components.Schemas.AccountOut) {
        self.init(
            AccountSummary(listed: account), path: account.path,
            assetKind: account.asset.flatMap { $0.kind.value2 ?? $0.kind.value1?.rawValue },
            provider: account.feedProvider, isHidden: account.hiddenAt != nil,
            isClosed: account.closedAt != nil)
    }

    /// The badges, in the web's words.
    public var badges: [String] {
        (isHidden ? ["hidden"] : []) + (isClosed ? ["closed"] : [])
    }

    /// "SimpleFIN", or "Entered by hand".
    public func syncedThrough(_ values: Values) -> String {
        provider.map { values.choice(.bankProvider, $0) } ?? "Entered by hand"
    }

    /// The row in one sentence: "Favorite, Savings, Savings account, hidden, $737.50, …".
    /// `lastSynced` is nil for an account without a connection, or while it is not known.
    public func spoken(_ values: Values, lastSynced: LastSynced?, now: Date) -> String {
        var parts = summary.isFavorite ? ["Favorite"] : []
        parts += [summary.name, values.accountTypeName(summary.type, assetKind: assetKind)]
        parts += badges
        parts.append(
            summary.balance == nil
                ? "balance not known"
                : values.spokenMoney(summary.balance, currency: summary.currency))
        parts.append(
            provider == nil ? syncedThrough(values) : "synced through \(syncedThrough(values))")
        switch lastSynced {
        case .never?: parts.append("not synced yet")
        case .at(let moment)?: parts.append("last synced \(values.timeAndAge(moment, now: now))")
        case nil: break
        }
        return parts.joined(separator: ", ")
    }
}

/// When a connection last brought anything.
public enum LastSynced: Hashable, Sendable {
    case never
    case at(Date)
}

/// A line of the Accounts page: a group, a part of Investments, or an account.
public struct AccountLine: Hashable, Sendable, Identifiable {
    public enum Content: Hashable, Sendable {
        /// Its accounts' total and how many they are.
        case heading(GroupedAccounts.Total, count: Int)
        case account(ListedAccount)
    }

    /// An account's own ID. A heading's says which one it is, for the folds.
    public let id: String
    public let name: String
    public let content: Content
    public let lines: [AccountLine]

    public var isHeading: Bool { account == nil }

    public var account: ListedAccount? {
        if case .account(let account) = content { account } else { nil }
    }

    init(_ account: ListedAccount) {
        id = account.id
        name = account.summary.name
        content = .account(account)
        lines = []
    }

    init(id: String, name: String, total: GroupedAccounts.Total, count: Int, lines: [AccountLine]) {
        self.id = id
        self.name = name
        content = .heading(total, count: count)
        self.lines = lines
    }

    /// The accounts in the sidebar's groups and order. A hidden or a closed account is in its own
    /// type's group, and in its total.
    public static func list(_ accounts: [ListedAccount]) -> [AccountLine] {
        let known = Dictionary(accounts.map { ($0.id, $0) }) { first, _ in first }
        func lines(_ members: [AccountSummary]) -> [AccountLine] {
            members.compactMap { known[$0.id].map(AccountLine.init) }
        }
        return GroupedAccounts.list(accounts.map(\.summary)).map { group in
            AccountLine(
                id: "group.\(group.id)", name: group.group.name, total: group.total,
                count: group.accounts.count,
                lines: group.parts.isEmpty
                    ? lines(group.accounts)
                    : group.parts.map { part in
                        AccountLine(
                            id: "part.\(part.id)", name: part.name, total: part.total,
                            count: part.accounts.count, lines: lines(part.accounts))
                    })
        }
    }

    /// The line with only the accounts whose name holds `text`. Nil when none does. A heading
    /// keeps its total and its count: they are the group's, not the search's.
    public func matching(_ text: String) -> AccountLine? {
        if case .heading(let total, let count) = content {
            let found = lines.compactMap { $0.matching(text) }
            return found.isEmpty
                ? nil
                : AccountLine(id: id, name: name, total: total, count: count, lines: found)
        }
        return name.localizedStandardContains(text) ? self : nil
    }

    /// A heading in one sentence: "Banking, 2 accounts, $2,000.75". Whether it is open is for the
    /// outline to say.
    public func spokenHeading(_ values: Values) -> String {
        guard case .heading(let total, let count) = content else { return name }
        let sum =
            switch total {
            case .amount(let money, let currency): values.spokenMoney(money, currency: currency)
            case .mixedCurrencies: "Mixed currencies"
            }
        return [name, values.count(count, "account", "accounts"), sum].joined(separator: ", ")
    }
}

extension Values {
    /// What an account is: "Checking account", "Credit card", or a hand-valued asset's kind.
    public func accountTypeName(_ type: String, assetKind: String? = nil) -> String {
        if type == "property" {
            let kinds = ChoiceKind.assetKind.words
            // A kind of a later server is "Other", as on the web.
            return kinds.first { $0.code == assetKind }?.words ?? "Other"
        }
        let label = choice(.accountType, type)
        let isPlain = ["checking", "savings", "cash", "brokerage"].contains(type)
        return isPlain ? "\(label) account" : label
    }
}

extension Reads {
    /// The accounts as the Accounts page lists them. Without the hidden and the closed ones it is
    /// the read that the sidebar has too, so nothing more is sent.
    public func watchAccounts(
        hidden: Bool, closed: Bool,
        _ onValue: @escaping @MainActor (Result<[ListedAccount], PurserError>) -> Void
    ) -> Watch {
        var query = [("include_balances", "true")]
        if hidden { query.append(("include_hidden", "true")) }
        if closed { query.append(("include_closed", "true")) }
        return watch(
            .get("/accounts", query: query), as: [Components.Schemas.AccountOut].self
        ) { onValue($0.map { $0.map(ListedAccount.init) }) }
    }
}

/// The headings a person folded on this Mac. What cannot be read means that all are open.
@MainActor public struct AccountFolds {
    private static let key = "AccountsFolded"
    private let preferences: UserDefaults
    public private(set) var folded: Set<String>

    public init(_ preferences: UserDefaults = .standard) {
        self.preferences = preferences
        folded = Set(preferences.stringArray(forKey: Self.key) ?? [])
    }

    public mutating func set(_ id: String, folded isFolded: Bool) {
        if isFolded { folded.insert(id) } else { folded.remove(id) }
        preferences.set(folded.sorted(), forKey: Self.key)
    }
}
