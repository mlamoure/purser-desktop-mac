import Observation

/// Starting Balance from Bank: the preview of an opening entry that brings the account to what its
/// bank reported.
@MainActor @Observable public final class StartingBalance {
    public struct Answer: Decodable, Hashable, Sendable {
        let status: String
        let amount: Money
        let bankBalance: Money?
        let bankDate: LedgerDay?
        let entryDate: LedgerDay?

        enum CodingKeys: String, CodingKey {
            case status, amount
            case bankBalance = "bank_balance"
            case bankDate = "bank_balance_date"
            case entryDate = "entry_date"
        }
    }

    public static let lead =
        "The bank's last reported balance sets an opening entry before the earliest transaction."

    /// Whether one that is there already is counted anew.
    public var again = false { didSet { if again != oldValue { ask() } } }
    /// What the server would do. Nil while it is asked.
    public private(set) var preview: Answer?
    public private(set) var problem: String?

    @ObservationIgnored private let writer: AccountWriter
    private let currency: String
    @ObservationIgnored private var asking: Task<Void, Never>?

    public init(_ account: AccountSettings, writer: AccountWriter) {
        self.writer = writer
        currency = account.currency
    }

    public func ask() {
        asking?.cancel()
        preview = nil
        problem = nil
        asking = Task { [weak self, writer, again] in
            do {
                let answer = try await writer.startingBalance(again: again, dryRun: true)
                if !Task.isCancelled { self?.preview = answer }
            } catch {
                if !Task.isCancelled { self?.problem = ErrorWords(error).sentence }
            }
        }
    }

    /// The server has something to post, or to take away.
    public var canSave: Bool { ["set", "removed"].contains(preview?.status) }

    public func words(_ values: Values) -> String? {
        guard let preview else { return nil }
        let amount = values.money(preview.amount, currency: currency)
        // Counted anew, the server names no day.
        let entry =
            "The starting balance" + (preview.entryDate.map { " on \(values.day($0))" } ?? "")
        let outcome =
            switch preview.status {
            case "set": "\(entry) would be \(amount)."
            case "unchanged": "\(entry) is \(amount) already."
            case "removed": "The transactions add up to it, so the starting balance would go."
            default: "The transactions add up to it, so no starting balance is needed."
            }
        return "The bank reported \(values.money(preview.bankBalance, currency: currency)) on "
            + "\(values.day(preview.bankDate)). \(outcome)"
    }

    /// Sets it, and says what became of it. After an answer that was lost, the next try finds it set.
    public func save(_ values: Values) async throws -> String {
        let done = try await writer.startingBalance(again: again, dryRun: false)
        let amount = values.money(done.amount, currency: currency)
        let day = done.entryDate.map { " on \(values.day($0))" } ?? ""
        return switch done.status {
        case "set": "Starting balance set: \(amount)\(day)."
        case "unchanged": "The starting balance\(day) is \(amount) already."
        case "removed": "The starting balance was removed."
        default: "No starting balance is needed."
        }
    }
}
