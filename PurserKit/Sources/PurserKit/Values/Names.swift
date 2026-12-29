import Foundation
import PurserAPI

/// Accounts and categories by name. The server names them by path (`expenses.food.groceries`);
/// people know them as "Groceries".
public struct PathNames: Sendable {
    private let names: [String: String]

    public init(_ names: some Sequence<(path: String, name: String)>) {
        self.names = Dictionary(names.map { ($0.path, $0.name) }) { _, last in last }
    }

    public init(_ accounts: some Sequence<Components.Schemas.AccountOut>) {
        self.init(accounts.lazy.map { (path: $0.path, name: $0.name) })
    }

    /// A path no list knows shows its last part as words, never the path itself.
    public func name(_ path: String) -> String {
        if path.isEmpty { return Values.missing }
        return names[path] ?? Self.lastPart(path)
    }

    /// Where the name alone is unclear: `Food & drink › Coffee`. Leaves out the root.
    public func withParents(_ path: String) -> String {
        let parts = path.split(separator: ".")
        guard parts.count > 2 else { return name(path) }
        return (2...parts.count).map { name(parts.prefix($0).joined(separator: ".")) }
            .joined(separator: " › ")
    }

    /// What a row's category cell shows: a category, `[account path]` for a transfer to or from
    /// that account, or a securities trade.
    public func category(_ value: String?, moneyIn: Bool = false) -> String {
        guard let value, !value.isEmpty else { return Values.missing }
        if value == CategoryChoice.securitiesTrade { return "Securities trade" }
        guard value.hasPrefix("["), value.hasSuffix("]") else { return name(value) }
        return Self.transfer(name(String(value.dropFirst().dropLast())), moneyIn: moneyIn)
    }

    static func transfer(_ account: String, moneyIn: Bool) -> String {
        "Transfer \(moneyIn ? "from" : "to") \(account)"
    }

    private static func lastPart(_ path: String) -> String {
        Values.plainWords(path.split(separator: ".").last.map(String.init) ?? path)
    }
}

/// One thing a category field offers.
public struct CategoryChoice: Hashable, Sendable, Identifiable {
    /// Stands for a purchase or sale of securities. No category's path has a colon.
    public static let securitiesTrade = ":securities_trade"

    /// What the server takes: a category's path, `[account path]`, or `securitiesTrade`.
    public let value: String
    /// `Groceries`
    public let name: String
    /// With its parents, `Food & drink › Groceries`.
    public let fullName: String
    /// How far it is indented in the list.
    public let depth: Int
    /// The name, and its parent's beside it where another choice has the same name.
    public fileprivate(set) var label: String

    public var id: String { value }
}

/// The categories, and the accounts money can move to, as a category field offers them.
public struct CategoryList: Sendable {
    public struct Offer: Sendable {
        /// The row brings money in, so a transfer is from an account.
        public var moneyIn: Bool
        public var transfers: Bool
        /// For a register whose holdings come from the bank feed.
        public var securitiesTrade: Bool
        /// Only for a correction of a posted row, which may be on an account closed since.
        public var closedAccounts: Bool

        public init(
            moneyIn: Bool = false, transfers: Bool = true, securitiesTrade: Bool = false,
            closedAccounts: Bool = false
        ) {
            self.moneyIn = moneyIn
            self.transfers = transfers
            self.securitiesTrade = securitiesTrade
            self.closedAccounts = closedAccounts
        }
    }

    /// In the order of the list.
    public private(set) var choices: [CategoryChoice]
    /// What one of them is called where a text is none: "Choose a category from the list."
    public let noun: String
    private let names: PathNames
    private let moneyIn: Bool

    public init() {
        self.init(categories: [], accounts: [], account: nil)
    }

    /// `account` is the path of the register the field is in: money does not move to itself.
    /// Closed accounts take no new transactions, so they are not offered.
    public init(
        categories: [Components.Schemas.AccountOut], accounts: [Components.Schemas.AccountOut],
        account: String?, offer: Offer = Offer()
    ) {
        noun = "a category"
        names = PathNames(categories + accounts)
        moneyIn = offer.moneyIn
        var depths: [String: Int] = [:]
        var choices: [CategoryChoice] = []
        for category in categories {
            let parent = category.path.split(separator: ".").dropLast().joined(separator: ".")
            let depth = depths[parent].map { $0 + 1 } ?? 0
            depths[category.path] = depth
            choices.append(
                CategoryChoice(
                    value: category.path, name: category.name,
                    fullName: names.withParents(category.path), depth: depth,
                    label: category.name))
        }
        if offer.securitiesTrade {
            choices.append(Self.flat(CategoryChoice.securitiesTrade, "Securities trade"))
        }
        if offer.transfers {
            for target in accounts
            where target.path != account && !target.isVirtual
                && (offer.closedAccounts || target.closedAt == nil)
            {
                choices.append(
                    Self.flat(
                        "[\(target.path)]",
                        PathNames.transfer(target.name, moneyIn: offer.moneyIn)))
            }
        }
        let uses = Dictionary(grouping: choices, by: \.name).mapValues(\.count)
        self.choices = choices.map { choice in
            guard uses[choice.name, default: 0] > 1 else { return choice }
            var choice = choice
            let parents = choice.fullName.split(separator: " › ").dropLast()
            // A root category has no parent, and the server's names differ among accounts.
            if let parent = parents.last { choice.label = "\(choice.name) (\(parent))" }
            return choice
        }
    }

    /// The accounts themselves, by their identifiers, closed ones marked: for a list that is
    /// narrowed to one.
    public init(filteringBy accounts: [Components.Schemas.AccountOut]) {
        noun = "an account"
        names = PathNames(accounts)
        moneyIn = false
        choices = AccountFilter.Account.list(accounts).map { Self.flat($0.id, $0.label) }
    }

    /// This list between choices of a page's own, each a value no category has and its name.
    func between(
        first: [(value: String, name: String)], last: [(value: String, name: String)]
    ) -> CategoryList {
        var list = self
        list.choices = first.map(Self.flat) + choices + last.map(Self.flat)
        return list
    }

    private static func flat(_ value: String, _ name: String) -> CategoryChoice {
        CategoryChoice(value: value, name: name, fullName: name, depth: 0, label: name)
    }

    /// The choice for a value. One that is not offered (a transfer to a closed account, a category
    /// still being read) is named from its path.
    public func choice(for value: String) -> CategoryChoice {
        choices.first { $0.value == value }
            ?? Self.flat(value, names.category(value, moneyIn: moneyIn))
    }

    /// The first choice that what was typed is the start of, by its label or its full name.
    public func completion(of typed: String) -> (choice: CategoryChoice, text: String)? {
        guard !typed.isEmpty else { return nil }
        for text in [\CategoryChoice.label, \.fullName] {
            if let choice = choices.first(where: { Self.starts($0[keyPath: text], with: typed) }) {
                return (choice, choice[keyPath: text])
            }
        }
        return nil
    }

    /// What a finished text stands for. Nil when it is no choice, or more than one.
    public func choice(named text: String) -> CategoryChoice? {
        let text = text.trimmingCharacters(in: .whitespaces)
        for name in [\CategoryChoice.label, \.fullName, \.name] {
            let found = choices.filter {
                $0[keyPath: name].compare(text, options: Self.loosely) == .orderedSame
            }
            if found.count == 1 { return found[0] }
        }
        return nil
    }

    private static let loosely: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    private static func starts(_ text: String, with typed: String) -> Bool {
        text.range(of: typed, options: loosely.union(.anchored)) != nil
    }
}

extension CategoryList: Hashable {
    public static func == (a: Self, b: Self) -> Bool { a.choices == b.choices }
    public func hash(into hasher: inout Hasher) { hasher.combine(choices) }
}
