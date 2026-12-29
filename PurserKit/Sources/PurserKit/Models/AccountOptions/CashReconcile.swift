import Foundation
import Observation

/// Reconciles a brokerage account's cash to a statement. Its holdings are no part of it.
public struct CashReconcile: Hashable, Sendable {
    public struct Answer: Decodable, Hashable, Sendable {
        let asOf: LedgerDay?
        let statementBalance: Money
        let registerBalance: Money
        let adjustment: Money
        let category: String?
        let rowsCleared: Int?

        enum CodingKeys: String, CodingKey {
            case adjustment, category
            case asOf = "as_of"
            case statementBalance = "statement_balance"
            case registerBalance = "ledger_balance"
            case rowsCleared = "rows_cleared"
        }

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            asOf = LedgerDay(try values.decode(String.self, forKey: .asOf))
            statementBalance = try values.decode(Money.self, forKey: .statementBalance)
            registerBalance = try values.decode(Money.self, forKey: .registerBalance)
            adjustment = try values.decode(Money.self, forKey: .adjustment)
            category = try values.decodeIfPresent(String.self, forKey: .category)
            rowsCleared = try values.decodeIfPresent(Int.self, forKey: .rowsCleared)
        }
    }

    public static let longestNote = 500

    public var day: LedgerDay
    public var balance: Money?
    /// The statement also counts what is still pending.
    public var includesPending = false
    public var note = ""

    public init(day: LedgerDay) { self.day = day }

    func body(dryRun: Bool) -> JSONValue {
        var body: [String: JSONValue] = [
            "as_of": .string(day.iso), "statement_balance": .string(balance?.string ?? "0"),
            "component": "cash", "basis": includesPending ? "pending_inclusive" : "posted",
            "dry_run": .bool(dryRun),
        ]
        if !note.trimmedText.isEmpty { body["note"] = .string(note.trimmedText) }
        return .object(body)
    }

}

/// The cash sheet: what is typed, and what the server would do with exactly that.
@MainActor @Observable public final class CashReconcileModel {
    public var cash: CashReconcile {
        didSet { if cash != oldValue { ask(after: pause) } }
    }
    /// Why the server would not.
    public private(set) var problem: String?

    private var answered: (cash: CashReconcile, answer: CashReconcile.Answer)?
    @ObservationIgnored private let writer: AccountWriter
    @ObservationIgnored private let pause: Duration
    @ObservationIgnored private var asking: Task<Void, Never>?

    public init(day: LedgerDay, writer: AccountWriter, pause: Duration = .milliseconds(300)) {
        cash = CashReconcile(day: day)
        self.writer = writer
        self.pause = pause
    }

    /// The answer to what is typed now. An answer to anything else does not stand.
    public var preview: CashReconcile.Answer? {
        cash.balance != nil && answered?.cash == cash ? answered?.answer : nil
    }

    private func ask(after pause: Duration) {
        asking?.cancel()
        problem = nil
        guard cash.balance != nil else { return }
        asking = Task { [weak self, writer, cash] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            do {
                let answer = try await writer.reconcile(cash, dryRun: true)
                if !Task.isCancelled { self?.answered = (cash, answer) }
            } catch {
                if !Task.isCancelled { self?.problem = ErrorWords(error).sentence }
            }
        }
    }

    /// What was previewed, to be sent as it is. A field can hold a figure back until the save takes
    /// it: that was never previewed, so it is asked about and nothing is sent.
    public func confirm() throws -> CashReconcile {
        guard preview != nil else {
            ask(after: .zero)
            throw CancellationError()
        }
        return cash
    }

    public func save(_ confirmed: CashReconcile) async throws -> CashReconcile.Answer {
        try await writer.reconcile(confirmed, dryRun: false)
    }
}

extension CashReconcile.Answer {
    /// What reconciling would do.
    public func preview(_ values: Values, currency: String, names: PathNames) -> String {
        func money(_ money: Money) -> String { values.money(money, currency: currency) }
        var words =
            if adjustment.isZero {
                "The register already matches \(money(statementBalance)) on \(values.day(asOf)); "
                    + "nothing would be posted."
            } else {
                "The register shows \(money(registerBalance)) on \(values.day(asOf)). Reconciling "
                    + "posts an adjustment of "
                    + values.money(adjustment, currency: currency, sign: .always)
                    + " to \(category.map(names.name) ?? "Reconciliation adjustments")."
            }
        if let rowsCleared {
            words += " \(values.count(rowsCleared, "row", "rows")) would be marked cleared."
        }
        return words
    }

    /// What it did.
    public func result(_ values: Values, currency: String) -> String {
        var words =
            if adjustment.isZero {
                "Reconciled: the register already matched the statement."
            } else {
                "Reconciled: an adjustment of "
                    + values.money(adjustment, currency: currency, sign: .always)
                    + " on \(values.day(asOf))."
            }
        if let rowsCleared, rowsCleared > 0 {
            words += " \(values.count(rowsCleared, "row", "rows")) marked cleared."
        }
        return words
    }
}
