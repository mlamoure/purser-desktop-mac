import Foundation

/// An account's settings while a sheet changes them. Only what differs from the account is sent:
/// the server asks an administrator for some settings even when they stay as they are.
public struct AccountDraft: Hashable, Sendable {
    public let account: AccountSettings

    public var name: String
    public var path: String
    public var description: String
    public var type: String
    public var minimumBalance: Money?
    public var creditLimit: Money?
    /// As typed.
    public var statementDay: String
    public private(set) var kind: String?
    /// Nil after the kind changed, until the person chooses: the server then fills it by the kind.
    public var group: String?
    public var taxType: String?
    public var lotMethod: String
    public var holdingsSource: String
    public var keepsCashInStep: Bool
    public var feedBalanceIsCash: Bool
    public var flipsSign: Bool
    public var feedStart: LedgerDay?
    public var costBasis: String
    public var driftBasis: String?
    public var securedBy: String?

    public init(_ account: AccountSettings) {
        self.account = account
        name = account.name
        path = account.path
        description = account.description ?? ""
        type = account.type
        minimumBalance = account.minimumBalance
        creditLimit = account.creditLimit
        statementDay = account.statementDay.map(String.init) ?? ""
        kind = account.kind
        group = account.group
        taxType = account.taxType
        lotMethod = account.lotMethod
        holdingsSource = account.holdingsSource
        keepsCashInStep = account.keepsCashInStep
        feedBalanceIsCash = account.feedBalanceIsCash
        flipsSign = account.flipsSign
        feedStart = account.feedStart
        costBasis = account.costBasis
        driftBasis = account.driftBasis
        securedBy = account.securedBy
    }

    /// The kind sets the group and the tax type.
    public mutating func choose(kind: String?) {
        guard kind != self.kind else { return }
        self.kind = kind
        let isBack = kind == account.kind
        group = isBack ? account.group : nil
        taxType = isBack ? account.taxType : nil
    }

    // MARK: Problems

    /// Why it cannot be saved, by the field's name. Nil when it can.
    public func problem(_ values: Values) -> (field: String, message: String)? {
        if name.trimmed.isEmpty { return ("name", "Enter a name.") }
        if path.trimmed.isEmpty { return ("path", "Enter an account path.") }
        if let creditLimit, creditLimit.isNegative || creditLimit.isZero {
            return (
                "creditLimit", "Enter a positive amount such as \(values.example("10000.00"))."
            )
        }
        if !statementDay.trimmed.isEmpty, day == nil {
            return ("statementDay", "Enter a day from 1 to 31.")
        }
        return nil
    }

    private var day: Int? {
        let text = statementDay.trimmed
        guard text.count <= 2, text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(text).flatMap { (1...31).contains($0) ? $0 : nil }
    }

    // MARK: Changes

    /// What the server is sent. Empty when nothing changed.
    public var changes: [String: JSONValue] {
        var changes: [String: JSONValue] = [:]
        func add<T: Equatable>(_ key: String, _ new: T, _ old: T, _ json: (T) -> JSONValue) {
            if new != old { changes[key] = json(new) }
        }
        func text(_ value: String?) -> JSONValue { value.map(JSONValue.string) ?? .null }
        add("name", name.trimmed, account.name, JSONValue.string)
        add("path", path.trimmed, account.path, JSONValue.string)
        let written = description.trimmed
        // The server reads null as unchanged here, and an empty text as none.
        add("description", written, account.description ?? "", JSONValue.string)
        add("type", type, account.type, JSONValue.string)
        add("min_balance", minimumBalance, account.minimumBalance) { text($0?.string) }
        add("credit_limit", creditLimit, account.creditLimit) { text($0?.string) }
        add("statement_close_day", day, account.statementDay) {
            $0.map { .number(Decimal($0)) } ?? .null
        }
        add("investment_kind", kind, account.kind, text)
        // Left to the server where the kind fills them.
        if let group { add("investment_group", group, account.group ?? "", JSONValue.string) }
        if let taxType { add("tax_treatment", taxType, account.taxType ?? "", JSONValue.string) }
        add("lot_method", lotMethod, account.lotMethod, JSONValue.string)
        add("holdings_source", holdingsSource, account.holdingsSource, JSONValue.string)
        add("balance_true_up", keepsCashInStep, account.keepsCashInStep, JSONValue.bool)
        add("feed_balance_is_cash", feedBalanceIsCash, account.feedBalanceIsCash, JSONValue.bool)
        add("feed_invert", flipsSign, account.flipsSign, JSONValue.bool)
        add("feed_start", feedStart, account.feedStart) { text($0?.iso) }
        add("feed_cost_basis", costBasis, account.costBasis, JSONValue.string)
        add("drift_basis_override", driftBasis, account.driftBasis, text)
        add("secured_by_id", securedBy, account.securedBy, text)
        // With another source these are other settings, which the sheet does not show then.
        if holdingsSource != account.holdingsSource {
            changes["balance_true_up"] = nil
            changes["feed_balance_is_cash"] = nil
        }
        // The kind is chosen again: the server's fill must not be kept from an equal value.
        if kind != account.kind {
            if let group { changes["investment_group"] = .string(group) }
            if let taxType { changes["tax_treatment"] = .string(taxType) }
        }
        return changes
    }

    // MARK: Questions

    public struct Question: Hashable, Sendable {
        public let text: String
        public let action: String
    }

    /// What is asked before this is saved. Nil for a change that needs no question.
    public func question(_ values: Values) -> Question? {
        let feed = account.feedName(values)
        if holdingsSource != account.holdingsSource {
            return holdingsSource == "manual"
                ? Question(
                    text: "Enter this account's holdings in Purser? Its \(feed) snapshots stay as "
                        + "history, and \(feed) no longer records holdings for it; its cash still "
                        + "syncs. Market data prices the holdings you enter.",
                    action: "Enter Holdings in Purser")
                : Question(
                    text: "Take this account's holdings from \(feed) again? The holdings entered "
                        + "in Purser stay in effect until the first sync after this switch, which "
                        + "replaces them from its date: a position \(feed) does not report ends "
                        + "there. The positions stay, read-only.",
                    action: "Take Holdings from \(feed)")
        }
        if flipsSign != account.flipsSign {
            return flipsSign
                ? Question(
                    text: "Flip the sign of every transaction the bank sends for this account from "
                        + "now on? Transactions already here keep their sign.",
                    action: "Flip the Sign")
                : Question(
                    text: "Stop flipping the sign of this account's transactions from now on? "
                        + "Transactions already here keep their sign.",
                    action: "Stop Flipping the Sign")
        }
        return nil
    }
}

extension String {
    var trimmedText: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    fileprivate var trimmed: String { trimmedText }
}
