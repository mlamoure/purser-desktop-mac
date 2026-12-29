/// Split entries on an account that no bank row fits any more (`GET /merges`): the web lists them
/// with Not cleared, each with Keep.
public struct OlderSplitEntries: Decodable, Sendable {
    public struct Entry: Decodable, Hashable, Sendable, Identifiable {
        public let transactionID: String
        public let line: Int
        public let date: LedgerDay?
        public let payee: String?
        public let memo: String?
        public let amount: Money
        let noCounterpart: Bool

        enum CodingKeys: String, CodingKey {
            case line, date, payee, memo, amount
            case transactionID = "transaction_id"
            case noCounterpart = "no_counterpart"
        }

        public var id: String { "\(transactionID):\(line)" }
        public var name: String { payee?.nonblank ?? memo?.nonblank ?? "Split" }

        /// Leaves the entry as recorded and stops waiting for a bank row.
        public func keep(account: String) -> APIRequest {
            .json(
                "POST", "/merges/keep",
                [
                    "entries": [
                        ["transaction_id": .string(transactionID), "line": .number(.init(line))]
                    ],
                    "account": .string(account), "dry_run": false,
                ])
        }
    }

    let accountID: String
    private let entries: [Entry]

    enum CodingKeys: String, CodingKey {
        case entries
        case accountID = "account_id"
    }

    public static let title = "Account reconciliation"
    public static let note =
        "These are older split entries no bank transaction fits. Keep leaves an entry as recorded and "
        + "stops waiting for one; Undo Keep in the split editor takes a Keep back."

    public static func request(account: String) -> APIRequest {
        .get("/merges", query: [("account", account)])
    }

    /// The entries of one account in the answer.
    public static func entries(_ groups: [OlderSplitEntries], account: String) -> [Entry] {
        groups.filter { $0.accountID == account }.flatMap(\.entries).filter(\.noCounterpart)
    }
}
