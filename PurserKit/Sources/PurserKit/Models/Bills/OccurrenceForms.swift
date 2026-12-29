import Foundation

// The small forms an expected occurrence has, and what the server gets from each.

/// Another amount or date for one occurrence.
public struct OccurrenceOverride: Hashable, Sendable {
    private let occurrence: Occurrence
    public var amount: Money?
    public var date: LedgerDay

    public init(_ occurrence: Occurrence) {
        self.occurrence = occurrence
        amount = occurrence.amount
        date = occurrence.date
    }

    /// Nil when nothing changed: a call would pin the occurrence for no reason. An empty amount
    /// is no change either.
    public var request: APIRequest? {
        var body: [String: JSONValue] = [:]
        if let amount, amount != occurrence.amount { body["amount"] = .money(amount) }
        if date != occurrence.date { body["date"] = .day(date) }
        return body.isEmpty
            ? nil : .json("PATCH", "/transactions/\(occurrence.id)", .object(body))
    }
}

/// The balance of the card statement that an occurrence pays.
public struct StatementForm: Hashable, Sendable {
    private let id: Occurrence.ID
    public var balance: Money?
    /// Nil where the person does not say.
    public var closed: LedgerDay?
    public var minimumDue: Money?

    public init(_ occurrence: Occurrence) {
        id = occurrence.id
        balance = occurrence.statementBalance
        closed = occurrence.statementDate
        minimumDue = occurrence.minimumDue
    }

    /// Nil without a balance.
    public var request: APIRequest? {
        guard let balance else { return nil }
        var body: [String: JSONValue] = [
            "transaction_id": .string(id), "statement_balance": .money(balance),
        ]
        if let closed { body["statement_date"] = .day(closed) }
        if let minimumDue { body["minimum_due"] = .money(minimumDue) }
        return .json("POST", "/schedules/statement-balance", .object(body))
    }
}

/// What says how sure one occurrence's amount or date is.
public struct EvidenceForm: Hashable, Sendable {
    public enum Dimension: String, CaseIterable, Sendable {
        case amount, date

        public var label: String { self == .amount ? "Amount" : "Date" }
    }

    private let id: Occurrence.ID
    public var dimension = Dimension.amount
    public var state = "estimated"
    public var source = "user"
    public var asOf: LedgerDay
    public var note = ""
    /// A new amount or date; nil keeps the current one.
    public var amount: Money?
    public var date: LedgerDay?

    public static let states = ["estimated", "confirmed"]
    public static let sources = [
        "history", "statement", "payroll", "invoice", "approval", "user", "agent", "other",
    ]
    public static let longestNote = 500

    private let isOtherSide: Bool

    /// `isOtherSide`: the row is under the transfer's other account, where the amount is typed as
    /// it reads there. The server takes it from the schedule's own.
    public init(_ occurrence: Occurrence, today: LedgerDay, isOtherSide: Bool = false) {
        id = occurrence.id
        asOf = today
        self.isOtherSide = isOtherSide
    }

    /// Nil without a note.
    public var request: APIRequest? {
        guard case .string(let note) = JSONValue.text(note) else { return nil }
        var evidence: [String: JSONValue] = [
            "state": .string(state), "source": .string(source), "as_of": .day(asOf),
            "note": .string(note),
        ]
        switch dimension {
        case .amount:
            if let amount { evidence["value"] = .money(isOtherSide ? amount.negated : amount) }
        case .date: if let date { evidence["value"] = .day(date) }
        }
        return .json(
            "PATCH", "/schedules/instances/\(id)/certainty",
            [dimension.rawValue: .object(evidence)])
    }
}
