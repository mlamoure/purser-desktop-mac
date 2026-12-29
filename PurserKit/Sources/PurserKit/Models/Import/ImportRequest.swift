import Foundation

/// Where an account of the file goes.
public enum ImportTarget: Hashable, Sendable {
    /// An account Purser has, by its path or its identifier.
    case account(String)
    case create(name: String?, type: String?, path: String?)
    case leaveOut

    init?(_ value: JSONValue) {
        switch value {
        case .string(let account): self = .account(account)
        case .null: self = .leaveOut
        case .object(let target):
            let create = target["create"]
            self = .create(
                name: create?["name"]?.string, type: create?["type"]?.string,
                path: create?["path"]?.string)
        default: return nil
        }
    }

    var json: JSONValue {
        switch self {
        case .account(let account): return .string(account)
        case .leaveOut: return .null
        case .create(let name, let type, let path):
            let fields = ["name": name, "type": type, "path": path]
            return ["create": .object(fields.compactMapValues { $0.map(JSONValue.string) })]
        }
    }

    public var isCreate: Bool { if case .create = self { true } else { false } }

    /// The same account, or a new one of the same type under whatever name: what the server
    /// suggests for one holds for the other.
    func isLike(_ other: ImportTarget?) -> Bool {
        if case .create(_, let type, _) = self, case .create(_, let otherType, _) = other {
            return type == otherType
        }
        return self == other
    }
}

/// Where a category of the file goes.
public enum ImportPlace: Hashable, Sendable {
    /// Where its own name puts it.
    case own
    /// A category's path.
    case category(String)
    case noCategory
    /// Its lines only correct an account's balance.
    case balanceAdjustment
}

/// Post the rows that were never marked cleared and are older than a day.
public struct ImportUnclearedRule: Hashable, Sendable {
    public var before: LedgerDay?
}

/// The choices of an import: what is sent with the file. It starts as the server suggests it, and
/// whatever in it this app does not know is sent back as it came.
public struct ImportRequest: Hashable, Sendable {
    private(set) var members: [String: JSONValue]

    init(_ members: [String: JSONValue] = [:]) { self.members = members }

    /// What the server suggests for a file, ready to change.
    public init(suggestedBy preview: ImportPreview) {
        members = preview.suggestedRequest?.members ?? [:]
        for key in ["account_map", "category_map", "account_options"]
        where members[key]?.members == nil { members[key] = [:] }
        if members["balance_only_categories"]?.items == nil {
            members["balance_only_categories"] = []
        }
        members["account_options"] = .object(
            (members["account_options"]?.members ?? [:]).mapValues(Self.said))
    }

    // MARK: Accounts

    var targets: [String: ImportTarget] {
        (members["account_map"]?.members ?? [:]).compactMapValues(ImportTarget.init)
    }

    /// Nil while nobody has chosen.
    public func target(of account: String) -> ImportTarget? {
        members["account_map"]?[account].flatMap(ImportTarget.init)
    }

    /// The cutoff and the flipped signs were for the target before: another one starts without
    /// any, and the server suggests its own (`completed`).
    public mutating func send(_ account: String, to target: ImportTarget?) {
        if let old = self.target(of: account), !old.isLike(target) {
            set(nil, for: account, in: "account_options")
        }
        set(target?.json, for: account, in: "account_map")
    }

    /// The first day whose rows are left to the bank feed.
    public func cutoff(of account: String) -> LedgerDay? {
        option("cutoff", of: account)?.string.flatMap(LedgerDay.init)
    }

    public mutating func setCutoff(_ day: LedgerDay?, of account: String) {
        setOption("cutoff", to: day.map { .string($0.iso) } ?? .null, of: account)
    }

    public func flipsSigns(of account: String) -> Bool { option("invert", of: account) == true }

    /// Whether the server suggested a flip for its target, or the person answered about one.
    func asksAboutSigns(of account: String) -> Bool { option("invert", of: account) != nil }

    public mutating func setFlipsSigns(_ flips: Bool, of account: String) {
        setOption("invert", to: .bool(flips), of: account)
    }

    /// The accounts to create that an earlier import made, by the account of the file.
    func alreadyMade(in preview: ImportPreview) -> [String: String] {
        var made: [String: String] = [:]
        for account in preview.accounts where target(of: account.name)?.isCreate == true {
            made[account.name] = account.foundCreated
        }
        return made
    }

    /// This request with what its preview says is missing. An account to create that is there
    /// already is the target itself: only for that does the server suggest a cutoff. Each target
    /// without options takes what the server suggests: where a bank feed takes over, and whether
    /// the amounts are reversed. What is set already stays.
    func completed(by preview: ImportPreview) -> ImportRequest {
        var new = self
        let made = alreadyMade(in: preview)
        for (account, path) in made { new.send(account, to: .account(path)) }
        for (account, options) in preview.suggestedRequest?["account_options"]?.members ?? [:] {
            // Those of a found account were suggested for a new one: they come with the next count.
            guard made[account] == nil, members["account_options"]?[account] == nil,
                let target = target(of: account), target != .leaveOut
            else { continue }
            new.set(Self.said(options), for: account, in: "account_options")
        }
        return new
    }

    /// Suggested options with the flip only where it is one. So a flip that is there was suggested
    /// or answered by the person, and is still asked about after they turn it off.
    private static func said(_ options: JSONValue) -> JSONValue {
        guard var members = options.members, members["invert"] != true else { return options }
        members.removeValue(forKey: "invert")
        return .object(members)
    }

    private func option(_ name: String, of account: String) -> JSONValue? {
        members["account_options"]?[account]?[name]
    }

    private mutating func setOption(_ name: String, to value: JSONValue, of account: String) {
        var options = members["account_options"]?[account]?.members ?? [:]
        options[name] = value
        set(.object(options), for: account, in: "account_options")
    }

    /// Close here what Quicken marks closed.
    public var closesClosed: Bool {
        get { members["close_closed"] == true }
        set { members["close_closed"] = .bool(newValue) }
    }

    public var uncleared: ImportUnclearedRule? {
        get {
            guard let rule = members["uncleared_older_than"], rule.members != nil else {
                return nil
            }
            return ImportUnclearedRule(before: rule["before"]?.string.flatMap(LedgerDay.init))
        }
        set {
            members["uncleared_older_than"] =
                newValue.map {
                    [
                        "action": "post",
                        "before": $0.before.map { .string($0.iso) } ?? .null,
                    ]
                } ?? .null
        }
    }

    // MARK: Categories

    public func place(of category: String) -> ImportPlace {
        if balanceOnly.contains(category) { return .balanceAdjustment }
        switch members["category_map"]?[category] {
        case .string(let path): return .category(path)
        case .null: return .noCategory
        default: return .own
        }
    }

    public mutating func send(category: String, to place: ImportPlace) {
        var balance = balanceOnly.filter { $0 != category }
        var mapped: JSONValue?
        switch place {
        case .own: break
        case .noCategory: mapped = .null
        case .balanceAdjustment: balance.append(category)
        case .category(let path): mapped = .string(path)
        }
        set(mapped, for: category, in: "category_map")
        members["balance_only_categories"] = .array(balance.map(JSONValue.string))
    }

    private var balanceOnly: [String] {
        members["balance_only_categories"]?.items?.compactMap(\.string) ?? []
    }

    // MARK: Investments

    public func symbol(of security: String) -> String {
        members["investments"]?["security_map"]?[security]?.string ?? ""
    }

    /// Whether the person enters the prices of a symbol, so that no price service is asked.
    public func entersPrices(of security: String) -> Bool {
        let symbol = Self.plain(symbol(of: security))
        return !symbol.isEmpty && byHand.contains(symbol)
    }

    public mutating func setSymbol(_ text: String, of security: String) {
        let wasByHand = entersPrices(of: security)
        let old = Self.plain(symbol(of: security))
        let new = Self.plain(text)
        changeInvestments { half in
            var map = half["security_map"]?.members ?? [:]
            // Not `nil`: for a JSON value that is `null`.
            map.removeValue(forKey: security)
            if !new.isEmpty { map[security] = .string(text) }
            half["security_map"] = .object(map)
        }
        setByHand(byHand.filter { $0 != old } + (wasByHand && !new.isEmpty ? [new] : []))
    }

    public mutating func setEntersPrices(_ enters: Bool, of security: String) {
        let symbol = Self.plain(symbol(of: security))
        guard !symbol.isEmpty else { return }
        setByHand(byHand.filter { $0 != symbol } + (enters ? [symbol] : []))
    }

    private var byHand: [String] {
        members["investments"]?["skip_providers"]?.items?.compactMap(\.string) ?? []
    }

    private mutating func setByHand(_ symbols: [String]) {
        changeInvestments { $0["skip_providers"] = .array(symbols.map(JSONValue.string)) }
    }

    private mutating func changeInvestments(_ change: (inout [String: JSONValue]) -> Void) {
        var half =
            members["investments"]?.members ?? ["security_map": [:], "skip_providers": []]
        change(&half)
        members["investments"] = .object(half)
    }

    private static func plain(_ symbol: String) -> String {
        symbol.trimmingCharacters(in: .whitespaces).uppercased()
    }

    // MARK: Sending

    /// As it is sent. The server refuses an investment half that names no account, so it goes
    /// without one when every investment account is left out.
    func toSend(for preview: ImportPreview) -> ImportRequest {
        guard members["investments"]?.members != nil else { return self }
        let isMapped = preview.accounts.contains { account in
            guard account.isInvestment, let target = target(of: account.name) else { return false }
            return target != .leaveOut
        }
        if isMapped { return self }
        var sent = self
        sent.members["investments"] = .null
        return sent
    }

    /// This request with what `kept` already chose, as far as the file still has the account or
    /// the category: after the file was read again in another date order.
    func keeping(_ kept: ImportRequest, for preview: ImportPreview) -> ImportRequest {
        var new = self
        for account in preview.accounts {
            if let target = kept.members["account_map"]?[account.name] {
                // The options of the first suggestion are not those of another target.
                new.send(account.name, to: kept.target(of: account.name))
                new.set(target, for: account.name, in: "account_map")
            }
        }
        for category in preview.categoryDetails {
            if let place = kept.members["category_map"]?[category.name] {
                new.set(place, for: category.name, in: "category_map")
            }
        }
        for (account, options) in kept.members["account_options"]?.members ?? [:] {
            new.set(options, for: account, in: "account_options")
        }
        if let balance = kept.members["balance_only_categories"], balance != .null {
            new.members["balance_only_categories"] = balance
        }
        new.members["uncleared_older_than"] = kept.members["uncleared_older_than"]
        return new
    }

    private mutating func set(_ value: JSONValue?, for name: String, in map: String) {
        var entries = members[map]?.members ?? [:]
        entries[name] = value
        members[map] = .object(entries)
    }
}

extension JSONValue {
    var string: String? { if case .string(let text) = self { text } else { nil } }
    var members: [String: JSONValue]? {
        if case .object(let members) = self { members } else { nil }
    }
    var items: [JSONValue]? { if case .array(let items) = self { items } else { nil } }
}
