import Foundation

/// A rule that acts on its own as transactions arrive.
public struct Rule: Hashable, Sendable, Identifiable {
    public enum Kind: String, Hashable, Sendable, CaseIterable, Identifiable {
        case categorize, rename
        case transfers = "transfer_link"

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .categorize: "Categorize"
            case .rename: "Rename"
            case .transfers: "Transfers"
            }
        }

        public var help: String {
            switch self {
            case .categorize:
                "Transactions a rule files to a category (or marks as a securities trade) as they "
                    + "arrive. In evaluation order: within a kind, the first match wins."
            case .rename: "Payees a rule renames as transactions arrive."
            case .transfers:
                "Pairs of transactions on two of your accounts that Purser links as one transfer, "
                    + "or a split's account line and the bank transaction that matches it. Made when you "
                    + "tick “Link these automatically from now on” as you link two transactions."
            }
        }
    }

    public enum State: String, Hashable, Sendable {
        case active, draft
        case paused = "disabled"
        case deleted = "archived"
    }

    public let id: String
    public let kind: Kind
    public let state: State
    public let priority: Int
    /// When it acts and what it does, in one sentence.
    public let sentence: String
    /// The predicate and action as the server keeps them.
    public let stored: String
    public let applied: Int
    public let lastApplied: Date?
    public let note: String?
    /// The account it files to is closed, so it files nothing.
    public let isTargetClosed: Bool
    /// What the two accounts of a transfer rule have.
    public let currency: String
    let answer: JSONValue

    /// Nil for a kind or a state this app does not know.
    init?(
        _ rule: JSONValue, name: @escaping (String) -> String, currencies: Currencies,
        values: Values
    ) {
        guard let id = rule.text("id"), let kind = rule.text("type").flatMap(Kind.init),
            let state = rule.text("state").flatMap(State.init)
        else { return nil }
        self.id = id
        self.kind = kind
        self.state = state
        answer = rule
        priority = rule.number("priority") ?? 0
        let pair = [rule.text("pair_account_a"), rule.text("pair_account_b")].compactMap(\.self)
        let currency = currencies.shared(by: pair)
        self.currency = currency
        let predicate = rule.text("predicate") ?? ""
        let action = rule.text("action") ?? ""
        stored = "\(predicate) \(action)"
        let words =
            rule.text("sentence").map { RuleSentence.readable($0, currency: currency, values) }
            ?? RuleSentence(name: name, currencies: currencies, values: values)
            .words(predicate, action)
        sentence = words.prefix(1).uppercased() + words.dropFirst()
        applied = rule.number("applied_count") ?? 0
        lastApplied = rule.moment("last_applied_at")
        note = rule.text("note")
        isTargetClosed = rule.flag("target_closed")
    }

    /// `Applied 3 times · last on Dec 19, 2026`.
    public func appliedWords(_ values: Values) -> String {
        let verb = kind == .transfers ? "Linked" : "Applied"
        var words = "\(verb) \(values.count(applied, "time", "times"))"
        if let lastApplied {
            words += " · last on \(values.day(LedgerDay(lastApplied, in: .gmt)))"
        }
        return words
    }

    // MARK: What can be done with it

    /// A command on a rule, as its buttons and its menu offer it.
    public enum Action: String, Hashable, Sendable {
        case activate = "Activate"
        case pause = "Pause"
        case resume = "Resume"
        case edit = "Edit…"
        case links = "Show Its Links…"
        case delete = "Delete…"
    }

    public var actions: [Action] {
        if state == .deleted { return [] }
        let change: Action? =
            switch state {
            case .draft: .activate
            case .active: .pause
            case .paused: .resume
            case .deleted: nil
            }
        return [change].compactMap(\.self) + (kind == .transfers ? [.edit, .links] : []) + [.delete]
    }

    public var deletion: String {
        kind == .transfers
            ? "It stops linking at once; the links it made stay." : "It stops running immediately."
    }
}

/// A pair of transactions a rule linked, that still stands.
public struct RuleLink: Hashable, Sendable, Identifiable {
    public let id: String
    public let day: LedgerDay?
    public let amount: Money?
    let isSplit: Bool
    let transaction: String?
    let merge: String?

    init(_ link: JSONValue) {
        transaction = link.text("transaction_id")
        merge = link.text("merge_id")
        id = [transaction, merge, link.text("linked_at")].map { $0 ?? "" }.joined(separator: "/")
        day = link.day("date")
        amount = link.money("amount")
        isSplit = link.text("kind") == "split" && link.text("merge_id") != nil
    }

    public var what: String { isSplit ? "Matched to a split entry" : "Linked as a transfer" }
    public var button: String { isSplit ? "Undo Match" : "Unlink" }

    var undoing: APIRequest {
        isSplit
            ? APIRequest(method: "DELETE", path: "/merges/\(merge ?? "")")
            : APIRequest(
                method: "POST", path: "/transactions/\(transaction ?? "")/unlink-transfer")
    }
}

/// The sheet that edits a transfer rule: what decides a match.
public struct TransferRuleForm: Hashable, Sendable {
    public enum Who: Hashable, Sendable { case anyone, payee, prefix }

    public let id: String
    public var one: String
    public var other: String
    public var who: Who
    /// The payee the rule was made for, which it can keep.
    public let payee: String?
    private let payeeID: String?
    public var prefix: String
    public var amount: Money?
    public var days: String
    public var start: LedgerDay?

    public init(_ rule: Rule) {
        let answer = rule.answer
        id = rule.id
        one = answer.text("pair_account_a") ?? ""
        other = answer.text("pair_account_b") ?? ""
        payeeID = answer.text("payee_scope_id")
        payee = payeeID == nil ? nil : answer.text("payee_scope") ?? ""
        prefix = answer.text("payee_prefix") ?? ""
        who = !prefix.isEmpty ? .prefix : payeeID != nil ? .payee : .anyone
        amount = answer.money("amount_exact")
        days = answer.number("own_window_days").map(String.init) ?? ""
        start = answer.day("effective_from")
    }

    /// What the two accounts have, for its amount.
    public func currency(_ accounts: [RulesModel.Account]) -> String {
        var currencies = Currencies()
        for account in accounts { currencies.add(account.currency, for: [account.id]) }
        return currencies.shared(by: [one, other].filter { !$0.isEmpty })
    }

    public var problem: (field: String, message: String)? {
        if one.isEmpty { return ("one", "Choose an account.") }
        if other.isEmpty { return ("other", "Choose an account.") }
        if who == .prefix, prefix.cleaned.isEmpty {
            return ("prefix", "Enter what the payee starts with.")
        }
        if !days.cleaned.isEmpty, !(Int(wholeNumber: days).map((0...14).contains) ?? false) {
            return ("days", "Days apart must be a whole number from 0 to 14.")
        }
        return nil
    }

    func request(confirming count: Int?) -> APIRequest {
        .json(
            "PATCH", "/rules/\(id)",
            [
                "pair_account_a": .string(one), "pair_account_b": .string(other),
                "payee_scope_id": who == .payee ? payeeID.map(JSONValue.string) ?? .null : .null,
                "match_field": who == .prefix ? "payee" : .null,
                "match_mode": who == .prefix ? "prefix" : .null,
                "match_text": who == .prefix ? .string(prefix.cleaned) : .null,
                "amount_exact": amount.map { .string($0.string) } ?? .null,
                "window_days": Int(wholeNumber: days).map { .number(Decimal($0)) } ?? .null,
                "effective_from": start.map { .string($0.iso) } ?? .null,
                "confirm_links": count.map { .number(Decimal($0)) } ?? .null,
            ])
    }

    public static let direction = "Either direction: money from one to the other, or back."
}
