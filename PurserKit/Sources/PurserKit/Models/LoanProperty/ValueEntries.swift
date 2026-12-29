import Foundation

// What the sheets of a property and a loan send, and what they say afterwards, in the web's words.
// The balance of a loan is the amount owed: positive when it is typed, whatever the ledger holds.

/// Records what a property is worth, or what is owed on a loan, on a day. The server posts the
/// difference from the register.
public struct ValueRecord: Hashable, Sendable {
    public struct Answer: Decodable, Hashable, Sendable {
        let asOf: LedgerDay
        let adjustment: Money

        enum CodingKeys: String, CodingKey {
            case adjustment
            case asOf = "as_of"
        }

        public func result(isLoan: Bool, currency: String, _ values: Values) -> String {
            let what = isLoan ? "balance" : "value"
            guard !adjustment.isZero else {
                return "The \(what) already matched; nothing was posted."
            }
            let change = values.money(adjustment, currency: currency, sign: .always)
            return "\(what.capitalized) set: a change of \(change) on \(values.day(asOf))."
        }
    }

    public var amount: Money?
    public var day: LedgerDay
    public var source = ""

    public init(today: LedgerDay) { day = today }

    public static let longestNote = 500

    static func amountProblem(_ values: Values) -> String {
        "Enter an amount such as \(values.exampleAmount)."
    }

    public func problem(_ values: Values) -> (field: String, message: String)? {
        amount.flatMap { !$0.isNegative && $0.decimalPlaces <= 4 ? $0 : nil } == nil
            ? ("amount", ValueRecord.amountProblem(values)) : nil
    }

    var body: JSONValue {
        var body: [String: JSONValue] = [
            "as_of": .string(day.iso), "statement_balance": .string(amount?.string ?? "0"),
            "basis": "posted", "component": "balance", "dry_run": false,
        ]
        if !source.trimmedText.isEmpty { body["note"] = .string(source.trimmedText) }
        return .object(body)
    }

    public static func help(isLoan: Bool) -> String {
        isLoan
            ? "The amount owed, as the lender’s statement shows it. Purser posts the difference "
                + "from the register on that date. Enter balances oldest first: an entry on a date "
                + "shifts every later day."
            : "Purser posts the difference from the value on that date as a change in value. Enter "
                + "values oldest first: an entry on a date shifts every later day."
    }
}

/// Records by how much a value or a balance changed.
public struct ValueChange: Hashable, Sendable {
    public struct Answer: Decodable, Hashable, Sendable {
        let balance: Money

        public func result(isLoan: Bool, currency: String, _ values: Values) -> String {
            let now = values.money(balance, currency: currency)
            return "Recorded. \(isLoan ? "Balance" : "Value") now \(now)."
        }
    }

    /// `revaluation`, or `capital` for money put into a property.
    public var kind = "revaluation"
    public var amount: Money?
    public var day: LedgerDay
    public var source = ""

    public init(today: LedgerDay) { day = today }

    public func problem(_ values: Values) -> (field: String, message: String)? {
        amount.flatMap { !$0.isZero && $0.decimalPlaces <= 4 ? $0 : nil } == nil
            ? ("amount", ValueRecord.amountProblem(values)) : nil
    }

    var body: JSONValue {
        var body: [String: JSONValue] = [
            "as_of": .string(day.iso), "amount": .string(amount?.string ?? "0"),
            "kind": .string(kind),
        ]
        if !source.trimmedText.isEmpty { body["note"] = .string(source.trimmedText) }
        return .object(body)
    }

    public static func help(isLoan: Bool) -> String {
        isLoan
            ? "Positive when the amount owed fell, negative when it grew (interest, a fee, a "
                + "draw). A payment from a tracked account is a transfer to this loan in that "
                + "account’s register."
            : "Positive when it gained value, negative when it lost value. Money put in is a "
                + "purchase or an improvement no tracked account paid; one paid from a tracked "
                + "account is a transfer to this asset in that account’s register."
    }
}

/// What a property is.
public struct PropertyDetails: Hashable, Sendable {
    public var kind: String
    public var acquired: LedgerDay?
    public var description: String
    /// Days, as typed.
    public var reminder: String

    public static let longestDescription = 500
    public static let help =
        "With a reminder, Purser flags the asset (and tells your agent) when its value has not "
        + "been updated for that many days. Leave it empty for no reminder."

    public init(_ asset: PropertyAccount.Asset?) {
        kind = asset?.kind ?? "other"
        acquired = asset?.acquired
        description = asset?.description ?? ""
        reminder = asset?.reminder.map(String.init) ?? ""
    }

    private var days: Int? {
        let text = reminder.trimmedText
        guard (1...4).contains(text.count), text.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }
        return Int(text)
    }

    public var problem: (field: String, message: String)? {
        if !reminder.trimmedText.isEmpty, days == nil {
            return ("reminder", "Enter a number of days, such as 35.")
        }
        return nil
    }

    var body: JSONValue {
        [
            "asset_kind": .string(kind), "acquired_on": acquired.map { .string($0.iso) } ?? .null,
            "asset_description": description.trimmedText.isEmpty
                ? .null : .string(description.trimmedText),
            "revalue_after_days": days.map { .number(Decimal($0)) } ?? .null,
        ]
    }
}

/// Sells or writes off a property: first what that would do, then the same for good.
public struct Disposal: Hashable, Sendable {
    public struct Answer: Decodable, Hashable, Sendable {
        let asOf: LedgerDay
        let left: Money
        let change: Money
        let gain: Money

        enum CodingKeys: String, CodingKey {
            case gain
            case asOf = "as_of"
            case left = "value_before"
            case change = "closing_change"
        }

        private var kind: String { gain.isNegative ? "loss" : "gain" }

        /// The last line is a warning when nothing was sold: the whole value goes.
        public func preview(balance: Money?, currency: String, _ values: Values) -> (
            lines: [String], warning: String?
        ) {
            func signed(_ money: Money) -> String {
                values.money(money, currency: currency, sign: .always)
            }
            return (
                [
                    "Left on the asset on \(values.day(asOf)): "
                        + "\(values.money(left, currency: currency)), posted as a change in value "
                        + "of \(signed(change)).",
                    "Total \(kind): \(signed(gain))",
                ],
                left == balance
                    ? "No proceeds are recorded, so its whole value is written off." : nil
            )
        }

        public func result(currency: String, _ values: Values) -> String {
            "Closed on \(values.day(asOf)). Total \(kind): "
                + "\(values.money(gain, currency: currency, sign: .always))."
        }
    }

    public var day: LedgerDay
    public var note = ""

    public init(today: LedgerDay) { day = today }

    public static let lead =
        "First record the sale’s money as transfers out of this asset (the deposit of the "
        + "proceeds, a loan payoff), in those accounts’ registers. Whatever is left then is the "
        + "rest of its change in value, and the account closes at zero."

    func body(dryRun: Bool) -> JSONValue {
        var body: [String: JSONValue] = ["as_of": .string(day.iso), "dry_run": .bool(dryRun)]
        if !note.trimmedText.isEmpty { body["note"] = .string(note.trimmedText) }
        return .object(body)
    }
}

/// What a loan's page says when there are no terms.
public enum LoanBalance {
    public static let lead =
        "The balance is the register. Record the balance your lender states, or a change the "
        + "register does not show (interest, a fee)."
    /// Of a loan that a bank connection fills.
    public static let followsLender =
        "This loan follows its lender: an entry you make is kept, and the next sync on or after "
        + "its date brings the balance back to the lender’s figure."
}
