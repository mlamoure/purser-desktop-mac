import Foundation

/// How an entry made by hand is counted until its bank row comes.
enum EntryMode: Hashable, Sendable {
    /// Every bank that sends rows for it has still to send one.
    case waits
    /// No bank will send a row.
    case posts
    /// A transfer that only one of its two banks sends a row for: that bank's account.
    case oneSide(String)
}

/// An account of a transfer, as far as its bank matters.
struct FedAccount: Hashable, Sendable {
    let path: String
    let name: String
    let type: String
    let hasFeed: Bool

    /// Its bank sends a row for its side of a transfer. A loan or a property follows the balance
    /// its feed reports instead.
    var sendsOwnRows: Bool { hasFeed && type != "loan" && type != "property" }
}

extension EntryMode {
    init(_ account: FedAccount, other: FedAccount? = nil) {
        guard let other else {
            self = account.hasFeed ? .waits : .posts
            return
        }
        self =
            switch (account.sendsOwnRows, other.sendsOwnRows) {
            case (true, true): .waits
            case (false, false): .posts
            case (true, false): .oneSide(account.name)
            case (false, true): .oneSide(other.name)
            }
    }

    /// A transfer's status. One account's own entry goes by its date.
    fileprivate var transferStatus: String {
        switch self {
        case .waits: "expected"
        case .posts: "posted"
        case .oneSide: "pending"
        }
    }

    func hint(isTransfer: Bool) -> String {
        switch self {
        case .waits:
            isTransfer
                ? "Both accounts have a bank feed, so the transfer waits for both bank "
                    + "transactions before it counts."
                : "The manual transaction counts from its date. When the bank’s transaction "
                    + "matches, it takes the entry’s place."
        case .oneSide(let name):
            "Only \(name)'s bank sends a transaction for this transfer, so it counts on both "
                + "accounts now; \(name)'s bank transaction joins it when it arrives."
        case .posts:
            isTransfer
                ? "Neither account's bank sends a transaction for this transfer, so it is posted "
                    + "and counts in both balances now."
                : "The manual transaction counts from its date."
        }
    }
}

/// What the fields of a row hold while it is typed: a new one, or one that is edited.
public struct RowFields: Hashable, Sendable {
    /// As the server limits it.
    public static let longestMemo = 500

    public var date: LedgerDay
    public var payee: String
    /// A category's path, or `[account path]`.
    public var category: String
    /// Negative is money out.
    public var amount: Money?
    public var memo: String

    public init(
        date: LedgerDay, payee: String = "", category: String = "", amount: Money? = nil,
        memo: String = ""
    ) {
        self.date = date
        self.payee = payee
        self.category = category
        self.amount = amount
        self.memo = memo
    }

    public init(_ row: RegisterTransaction) {
        self.init(
            date: row.date, payee: row.payee ?? "", category: row.categoryValue,
            amount: row.amount, memo: row.memo ?? "")
    }

    /// The account of a transfer.
    public var transferTarget: String? { Self.account(category) }

    static func account(_ category: String) -> String? {
        category.hasPrefix("[") && category.hasSuffix("]") && category.count > 2
            ? String(category.dropFirst().dropLast()) : nil
    }
}

extension RegisterTransaction {
    /// The line that a new row is typed in. Nothing of it reaches the server.
    public static func draft(on day: LedgerDay) -> RegisterTransaction {
        let values: JSONValue = [
            "id": "new", "date": .day(day), "status": "pending", "origin": "human",
        ]
        guard let data = try? JSONEncoder().encode(values),
            let row = try? JSONDecoder().decode(RegisterTransaction.self, from: data)
        else { preconditionFailure("a row needs only these") }
        return row
    }
}

/// Why a row cannot be saved as it is typed, and which field is wrong.
public struct RowProblem: LocalizedError, Hashable, Sendable {
    public enum Field: String, Hashable, Sendable {
        case account, date, payee, category, amount, memo
    }

    public let field: Field
    public let sentence: String
    public var errorDescription: String? { sentence }

    public static let account = RowProblem(
        field: .account, sentence: "Choose the account the transaction belongs to.")
    static let category = RowProblem(
        field: .category, sentence: "Choose a category or an account.")
    static func amount(_ values: Values) -> RowProblem {
        RowProblem(
            field: .amount,
            sentence: "Enter an amount such as \(values.example("-25.00")). Negative is money out.")
    }
    /// A new row is asked for its direction.
    static func newAmount(_ values: Values) -> RowProblem {
        RowProblem(
            field: .amount,
            sentence: "Enter an amount such as \(values.example("25.00")), without a sign.")
    }
}

/// A row that is not on the server yet.
struct NewRow: Hashable, Sendable {
    let account: FedAccount
    let fields: RowFields
    /// A transfer's other account.
    let other: FedAccount?
    let today: LedgerDay

    var mode: EntryMode { EntryMode(account, other: other) }

    /// Dated after today: a plan, listed under Upcoming until its day.
    var isAhead: Bool { fields.date > today }

    func request(_ values: Values) throws(RowProblem) -> APIRequest {
        guard !fields.category.isEmpty else {
            throw .category
        }
        guard let amount = fields.amount, amount.isStorable, !amount.isZero else {
            throw .newAmount(values)
        }
        guard let target = fields.transferTarget else {
            return RegisterWrites.add(
                account: account.path, category: fields.category, amount: amount,
                date: fields.date, status: isAhead ? "expected" : "pending", payee: fields.payee,
                memo: fields.memo)
        }
        // In a list across accounts the account can be chosen after the category.
        guard target != account.path else {
            throw RowProblem(
                field: .category,
                sentence: "A transfer goes to another account than \(account.name).")
        }
        // Which bank sends a row for it is not known until the other account is.
        guard other?.path == target else {
            throw RowProblem(field: .category, sentence: "That account is still loading.")
        }
        let (from, to) = amount.isNegative ? (account.path, target) : (target, account.path)
        return RegisterWrites.addTransfer(
            from: from, to: to, amount: amount.isNegative ? amount.negated : amount,
            date: fields.date, status: mode.transferStatus, payee: fields.payee, memo: fields.memo)
    }
}

/// The changes to a row that is there, against what it held when it was opened.
struct RowEdit: Hashable, Sendable {
    /// What the server has: a part that is saved moves here, so that it is never sent again.
    private(set) var saved: RowFields
    var fields: RowFields
    /// What the row became by a part of this edit that is saved: a later date makes a pending row a
    /// planned one. Nil until then.
    var own: RowState?

    init(_ row: RegisterTransaction) {
        saved = RowFields(row)
        fields = saved
    }

    var changesCategory: Bool { fields.category != saved.category }
    var changesMemo: Bool { Self.trimmed(fields.memo) != Self.trimmed(saved.memo) }
    /// The fields that a posted row's correction is of, its category aside.
    var changesLedger: Bool { !ledgerChanges.isEmpty }

    private var ledgerChanges: [String: JSONValue] {
        var body: [String: JSONValue] = [:]
        if fields.date != saved.date { body["date"] = .day(fields.date) }
        if Self.trimmed(fields.payee) != Self.trimmed(saved.payee) {
            body["payee"] = .string(Self.trimmed(fields.payee))
        }
        if let amount = fields.amount, amount != saved.amount {
            body["amount"] = .string(amount.string)
        }
        return body
    }

    func check(_ values: Values) throws(RowProblem) {
        if changesCategory, fields.category.isEmpty { throw .category }
        guard fields.amount != saved.amount else { return }
        guard let amount = fields.amount, amount.isStorable, !amount.isZero else {
            throw .amount(values)
        }
    }

    /// What a row that is edited in place sends, its category aside. Nil when nothing changed.
    func changes(account: String, _ values: Values) throws(RowProblem) -> [String: JSONValue]? {
        try check(values)
        var body = ledgerChanges
        // On a transfer the amount is this account's side.
        if body["amount"] != nil { body["account"] = .string(account) }
        if changesMemo { body["memo"] = .string(Self.trimmed(fields.memo)) }
        return body.isEmpty ? nil : body
    }

    /// What a posted row's reviewed edit sends. The memo is no part of a correction.
    func correction(
        account: String, _ values: Values
    ) throws(RowProblem) -> [String: JSONValue]? {
        try check(values)
        var body = ledgerChanges
        if changesCategory { body["category"] = .string(fields.category) }
        if body.isEmpty { return nil }
        body["account"] = .string(account)
        return body
    }

    /// The fields but for the category are on the server.
    mutating func savedFields() {
        let category = saved.category
        saved = fields
        saved.category = category
    }

    mutating func savedCategory() { saved.category = fields.category }

    /// A reviewed edit is on the server, which holds everything but the memo.
    mutating func savedCorrection() {
        let memo = saved.memo
        saved = fields
        saved.memo = memo
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension Money {
    /// The server keeps sixteen digits before the point and four after it.
    var isStorable: Bool {
        let parts = string.drop { $0 == "-" || $0 == "+" }.split(
            separator: ".", omittingEmptySubsequences: false)
        let places = parts.count == 2 ? parts[1] : ""
        return places.count <= 4 && parts[0].drop { $0 == "0" }.count <= 16
    }

    /// The exact sum. Nil when it has more digits than are kept: it is not known, and not zero.
    static func sum(_ amounts: some Sequence<Money>) -> Money? {
        Money(amounts.reduce(Decimal()) { $0 + $1.decimal }.description)
    }

    static let zero = Money("0") ?? { preconditionFailure("0 is an amount") }()

    public var unsigned: Money { isNegative ? negated : self }
}
