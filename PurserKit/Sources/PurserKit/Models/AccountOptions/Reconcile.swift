import Foundation

/// The values of a reconcile: what the server lists, what it is asked and what it answers.
public enum Reconcile {
    /// What the account is reconciled to.
    public enum Target: Hashable, Sendable {
        /// The balance the bank reported last.
        case online
        case statement
    }

    /// A transaction that is not cleared yet.
    public struct Item: Decodable, Hashable, Sendable, Identifiable {
        public let id: String
        public let date: LedgerDay?
        public let amount: Money
        let payee: String?
        public let memo: String?
        let description: String?
        /// The other account of a transfer, by name.
        let transferAccount: String?
        let kind: String
        /// The kind in the server's words: "Pending at the bank".
        public let kindName: String

        enum CodingKeys: String, CodingKey {
            case date, amount, payee, memo, description, kind
            case id = "transaction_id"
            case transferAccount = "transfer_account"
            case kindName = "kind_label"
        }

        var isPendingAtBank: Bool { kind == "pending_at_bank" }

        public var name: String {
            if let payee = payee?.nonblank { return payee }
            if let account = transferAccount?.nonblank {
                return PathNames.transfer(account, moneyIn: !amount.isNegative && !amount.isZero)
            }
            return description?.nonblank ?? kindName
        }
    }

    public struct OnlineBalance: Decodable, Hashable, Sendable {
        public let balance: Money
        public let date: LedgerDay
        let includesPending: Bool
        /// As a statement shows it: a card's is what is owed.
        let statementBalance: Money

        enum CodingKeys: String, CodingKey {
            case balance
            case date = "balance_date"
            case includesPending = "includes_pending"
            case statementBalance = "statement_balance"
        }
    }

    /// The answer of `GET /accounts/{id}/not-cleared`.
    public struct List: Decodable, Hashable, Sendable {
        public let asOf: LedgerDay
        public let items: [Item]
        public let online: OnlineBalance?

        enum CodingKeys: String, CodingKey {
            case items
            case asOf = "as_of"
            case online = "online_balance"
        }

        static func request(_ account: String, through day: LedgerDay?) -> APIRequest {
            .get(
                "/accounts/\(account)/not-cleared", query: day.map { [("as_of", $0.iso)] } ?? [])
        }
    }

    /// One question to the server. The figures on screen answer it, and Done sends the same one.
    struct Question: Hashable, Sendable {
        var target: Target
        var asOf: LedgerDay
        /// As a statement prints it. Nil while none is typed: the server then still adds up
        /// Purser's side, and nothing can be saved.
        var balance: Money?
        var ids: [String]

        func body(dryRun: Bool) -> JSONValue {
            [
                "as_of": .string(asOf.iso), "statement_balance": .string(balance?.string ?? "0"),
                "included_ids": .array(ids.map(JSONValue.string)), "dry_run": .bool(dryRun),
            ]
        }

        /// Whether a refusal is about a transaction that was sent: it cleared, moved or went
        /// since the list was read. Told by the ID it names, not by its words.
        func isRefusedForItem(_ error: any Error) -> Bool {
            guard case .refused(422, _, let message, _, _)? = PurserError(thrown: error) else {
                return false
            }
            return ids.contains { message.contains($0) }
        }
    }

    /// The server's answer to a question. Every figure of the sheet is in it.
    public struct Figures: Decodable, Hashable, Sendable {
        let asOf: LedgerDay
        /// Cleared, with what is ticked.
        public let total: Money
        public let cleared: Money?
        public let tickedCount: Int
        public let ticked: Money?
        /// The bank's figure, signed as Purser has it.
        public let target: Money
        public let difference: Money

        enum CodingKeys: String, CodingKey {
            case asOf = "as_of"
            case total = "ledger_balance"
            case cleared = "cleared_balance"
            case tickedCount = "included_count"
            case ticked = "included_total"
            case target = "target_balance"
            case difference = "adjustment"
        }

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            asOf = try values.decode(LedgerDay.self, forKey: .asOf)
            total = try values.decode(Money.self, forKey: .total)
            cleared = try values.decodeIfPresent(Money.self, forKey: .cleared)
            tickedCount = try values.decodeIfPresent(Int.self, forKey: .tickedCount) ?? 0
            ticked = try values.decodeIfPresent(Money.self, forKey: .ticked)
            target = try values.decode(Money.self, forKey: .target)
            difference = try values.decode(Money.self, forKey: .difference)
        }

        /// What the account's page says once it is done.
        public func result(_ values: Values, currency: String) -> String {
            let done =
                "Reconciled to \(values.nonzeroMoney(target, currency: currency)) as of "
                + "\(values.day(asOf))."
            if difference.isZero { return done }
            return done
                + " Adjustment recorded: \(values.nonzeroMoney(difference, currency: currency))."
        }
    }

    static let listChanged = "The list has changed. Check the figures again."
    static let future = "The ending date is in the future."
}
