import Foundation

/// Which way a new row's money goes. It is asked, and never read from a sign in the amount: a
/// payment typed without one would be saved as a deposit.
public enum MoneyDirection: CaseIterable, Hashable, Sendable {
    case out, `in`

    public static let label = "Direction"

    public var title: String {
        switch self {
        case .out: "Money Out"
        case .in: "Money In"
        }
    }

    public init(of amount: Money?) { self = amount.map { !$0.isNegative } == true ? .in : .out }

    /// The amount as the ledger has it: negative is money out.
    public func signed(_ amount: Money) -> Money {
        amount.isNegative == (self == .out) ? amount : amount.negated
    }
}

/// A new row while it is typed, and whether the server may have it already.
///
/// The server takes no key that would tell a repeated request from a second transaction. So a row
/// whose answer was lost is sent again only when the person says so, after the register was read.
@MainActor public final class NewRowEditing {
    public enum Saved: Sendable {
        case done(Added)
        /// The server may have saved it. Nothing more was sent.
        case doubt(SaveDoubt)
    }

    /// The row as it was sent: the fields may hold something else by now.
    public struct Added: Sendable {
        public let id: String
        /// Its account's identifier.
        public let account: String
        public let date: LedgerDay
        /// What becomes of it, while it waits for its bank row.
        public let notice: EditNotice?
    }

    public var fields: RowFields
    /// Of the account the row is for. Nil until one is chosen, and nothing is sent before.
    public var editor: RegisterEditor?
    /// What was sent and never answered, and to which account: another may be chosen since.
    private var unanswered: (fields: RowFields, editor: RegisterEditor)?
    /// The page lists rows dated ahead in another view than the one that is shown.
    public var hidesPlans = false

    public init(_ fields: RowFields, editor: RegisterEditor?) {
        self.fields = fields
        self.editor = editor
    }

    /// Saves the row, or asks again about the one that was not answered.
    public func save() async throws -> Saved {
        if let unanswered { return .doubt(await unanswered.editor.doubt(unanswered.fields)) }
        return try await send()
    }

    /// Saves it although the server may have it: the person looked and said so.
    public func saveAgain() async throws -> Saved { try await send() }

    /// The account that has the row, or may have it.
    public var account: String? { (unanswered?.editor ?? editor)?.account }

    /// What will become of the row as it is typed, or what it needs first.
    public var hint: String? {
        if let editor { editor.hint(fields) } else { RowProblem.account.sentence }
    }

    private func send() async throws -> Saved {
        guard let editor else { throw RowProblem.account }
        let sent = fields
        do {
            let notice = editor.saved(sent, hidesPlans: hidesPlans)
            let id = try await editor.add(sent)
            unanswered = nil
            return .done(Added(id: id, account: editor.account, date: sent.date, notice: notice))
        } catch let error as PurserError where error.mayHaveSaved {
            unanswered = (sent, editor)
            return .doubt(await editor.doubt(sent))
        }
    }
}

/// What to ask about a new row whose answer was lost.
public struct SaveDoubt: Hashable, Sendable {
    public struct Row: Hashable, Sendable {
        public let id: String
        public let date: LedgerDay
    }

    /// The register's newest row with the same date, payee, amount and account.
    public let found: Row?
    public let detail: String
    public static let question = "This transaction may already be saved."
}

extension PurserError {
    /// The server may have done what it was asked: its answer was lost, or could not be read.
    var mayHaveSaved: Bool {
        switch self {
        case .unreachable, .unreadable: true
        // 501 is the one that says that nothing was done.
        case .refused(let status, _, _, _, _): status >= 500 && status != 501
        default: false
        }
    }
}

extension RegisterEditor {
    /// Reads the day of a row that was sent, for one like it.
    func doubt(_ sent: RowFields) async -> SaveDoubt {
        struct Row: Decodable {
            let id: String
            let date: LedgerDay
            let payee: String?
            let amount: Money?
            let createdAt: Date?

            enum CodingKeys: String, CodingKey {
                case id, date, payee, amount
                case createdAt = "created_at"
            }
        }
        struct Page: Decodable { let items: [Row] }
        let lost = "The server's answer was lost."
        // A plan is listed as upcoming only.
        let query =
            RegisterFilters(dates: DayRange(start: sent.date, end: sent.date))
            .query(account: account, today: nil) + [("status", "upcoming"), ("limit", "200")]
        guard let context = page?.context,
            let rows = try? await client.get(.get("/transactions", query: query), as: Page.self)
        else {
            return SaveDoubt(
                found: nil,
                detail: "\(lost) The register could not be read again: look for the transaction "
                    + "there first.")
        }
        func plain(_ payee: String?) -> String {
            (payee ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        // The server may write a payee it knows its own way.
        let same = rows.items.filter {
            $0.date == sent.date && $0.amount == sent.amount && plain($0.payee) == plain(sent.payee)
        }
        guard
            let row = same.max(by: { $0.createdAt ?? .distantPast < $1.createdAt ?? .distantPast })
        else {
            return SaveDoubt(found: nil, detail: "\(lost) The register does not list it yet.")
        }
        let values = context.values
        let words = [
            context.day(row.date), row.payee,
            row.amount.map { values.money($0, currency: context.currency) },
        ].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
        // When it was added tells it from an earlier one just like it.
        let added = row.createdAt.map { ", added \(values.timeAndAge($0, now: .now))" } ?? ""
        return SaveDoubt(
            found: .init(id: row.id, date: row.date),
            detail: "\(lost) The register lists this one: \(words)\(added).")
    }
}
