import Foundation
import PurserAPI

/// Which accounts a report or a list counts, as the server's four parameters:
/// `include_accounts`, `exclude_accounts`, `include_account_types` and `exclude_account_types`.
///
/// Accounts and types each are a list of all but some, or of only these. The server allows both at
/// once, "only these, less those"; here that is a shorter list of only these.
public struct AccountFilter: Hashable, Sendable {
    public struct Account: Hashable, Sendable, Identifiable {
        public let id: String
        public let name: String
        public let type: String
        public let isClosed: Bool

        public init(id: String, name: String, type: String, isClosed: Bool = false) {
            self.id = id
            self.name = name
            self.type = type
            self.isClosed = isClosed
        }

        /// Every account but the virtual ones, closed ones too.
        public static func list(_ accounts: [Components.Schemas.AccountOut]) -> [Account] {
            accounts.filter { !$0.isVirtual }.map {
                Account(id: $0.id, name: $0.name, type: $0._type, isClosed: $0.closedAt != nil)
            }
        }

        public var label: String { isClosed ? "\(name) (closed)" : name }
    }

    public enum Part: Hashable, Sendable, CaseIterable { case accounts, types }

    public enum Mode: Hashable, Sendable, CaseIterable { case allExcept, onlyThese }

    /// What one token under the toolbar stands for, and takes away.
    public enum Token: Hashable, Sendable {
        case without(Part, String)
        case only(Part)
    }

    private struct List: Hashable, Sendable {
        var mode = Mode.allExcept
        /// The ones left out, or the only ones counted.
        var named: [String] = []
    }

    private var accounts = List()
    private var types = List()

    public init() {}

    /// Reads the filter back from a query.
    public init(query: [(String, String)]) {
        self.init()
        for part in Part.allCases {
            func values(_ key: String) -> [String]? {
                let found = query.filter { $0.0 == "\(key)_\(part.parameter)" }.map(\.1)
                return found.isEmpty ? nil : found.filter { !$0.isEmpty }.uniqued
            }
            let left = values("exclude") ?? []
            if let only = values("include") {
                self[part] = List(mode: .onlyThese, named: only.filter { !left.contains($0) })
            } else {
                self[part] = List(named: left)
            }
        }
    }

    /// What a read sends. One blank value counts nothing.
    public var query: [(String, String)] {
        Part.allCases.flatMap { part in
            let list = self[part]
            let only = list.mode == .onlyThese
            let key = "\(only ? "include" : "exclude")_\(part.parameter)"
            return only && list.named.isEmpty ? [(key, "")] : list.named.map { (key, $0) }
        }
    }

    /// Whether every account counts.
    public var isEmpty: Bool { self == AccountFilter() }

    public func mode(_ part: Part) -> Mode { self[part].mode }

    /// Whether an account's identifier, or a type, is ticked in its list.
    public func isOn(_ part: Part, _ key: String) -> Bool {
        self[part].named.contains(key) == (self[part].mode == .onlyThese)
    }

    public mutating func set(_ part: Part, _ key: String, on: Bool) {
        guard isOn(part, key) != on else { return }
        if let place = self[part].named.firstIndex(of: key) {
            self[part].named.remove(at: place)
        } else {
            self[part].named.append(key)
        }
    }

    /// What is ticked stays ticked: only whether an account that comes later counts changes.
    /// `all` is every key the list shows.
    public mutating func setMode(_ part: Part, _ mode: Mode, all: [String]) {
        guard mode != self[part].mode else { return }
        let named = all.filter { isOn(part, $0) == (mode == .onlyThese) }
        self[part] = List(mode: mode, named: named)
    }

    public func counts(_ account: Account) -> Bool {
        isOn(.accounts, account.id) && isOn(.types, account.type)
    }

    public var tokens: [Token] {
        Part.allCases.flatMap { part in
            self[part].mode == .onlyThese
                ? [.only(part)] : self[part].named.map { .without(part, $0) }
        }
    }

    public mutating func remove(_ token: Token) {
        switch token {
        case .without(let part, let key): set(part, key, on: true)
        case .only(let part): self[part] = List()
        }
    }

    /// `Without Mortgage`, `Only Checking and Savings`, `Without loan accounts`.
    public func words(_ token: Token, accounts: [Account], values: Values) -> String {
        func name(_ key: String) -> String {
            accounts.first { $0.id == key }?.name ?? "an account no longer listed"
        }
        func type(_ key: String) -> String { values.choice(.accountType, key).lowercased() }
        switch token {
        case .without(.accounts, let key): return "Without \(name(key))"
        case .without(.types, let key): return "Without \(type(key)) accounts"
        case .only(.accounts):
            let named = self.accounts.named
            if named.isEmpty { return "No accounts" }
            if named.count > 3 { return "Only \(named.count) accounts" }
            return "Only \(Self.joined(named.map(name)))"
        case .only(.types):
            if types.named.isEmpty { return "No account types" }
            return "Only \(Self.joined(types.named.map(type))) accounts"
        }
    }

    private static func joined(_ words: [String]) -> String {
        guard words.count > 1, let last = words.last else { return words.first ?? "" }
        return "\(words.dropLast().joined(separator: ", ")) and \(last)"
    }

    private subscript(part: Part) -> List {
        get { part == .accounts ? accounts : types }
        set { if part == .accounts { accounts = newValue } else { types = newValue } }
    }
}

extension AccountFilter.Part {
    fileprivate var parameter: String { self == .accounts ? "accounts" : "account_types" }
}

extension Array where Element: Hashable {
    fileprivate var uniqued: [Element] {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}
