import Foundation

/// What an import did, as the server answered the commit.
public struct ImportResult: Decodable, Hashable, Sendable {
    public struct Reconciled: Decodable, Hashable, Sendable, Identifiable {
        public struct Balance: Decodable, Hashable, Sendable {
            public let asOf: LedgerDay
            public let fileBalance: Money
            public let ledgerBalance: Money?
            public let difference: Money?

            enum CodingKeys: String, CodingKey {
                case difference
                case asOf = "as_of"
                case fileBalance = "file_balance"
                case ledgerBalance = "ledger_balance"
            }
        }

        public let fileAccount: String
        public let account: ImportAccount.Mapped?
        /// `matches`, `explained` or `differs`; nil for an account that was left out.
        public let status: String?
        public let balances: [Balance]

        public var id: String { fileAccount }
        /// The first year end that Purser and Quicken do not agree on.
        public var firstDifference: Balance? {
            balances.first { $0.difference.map { !$0.isZero } ?? false }
        }

        enum CodingKeys: String, CodingKey {
            case account, status, balances
            case fileAccount = "file_account"
        }
    }

    /// Closed in Quicken, and open in Purser.
    public struct LeftOpen: Decodable, Hashable, Sendable, Identifiable {
        public let fileAccount: String
        public let reason: String
        public let balance: Money
        public let detail: String?
        public var id: String { fileAccount }

        enum CodingKeys: String, CodingKey {
            case reason, balance, detail
            case fileAccount = "file_account"
        }
    }

    public struct Closed: Decodable, Hashable, Sendable {
        public let account: String
    }

    public struct Unpaired: Decodable, Hashable, Sendable {
        public let count: Int
    }

    public struct Investments: Decodable, Hashable, Sendable {}

    public let newTransactions: Int
    public let promoted: Int
    public let accountsCreated: [String]
    public let categoriesCreated: [String]
    public let perAccount: [String: ImportCounts]
    public let uncategorized: Int
    public let transfersUnpaired: Unpaired

    // A Quicken file's
    public let reconciliation: [Reconciled]?
    public let closed: [Closed]?
    public let leftOpen: [LeftOpen]?
    public let investments: Investments?

    enum CodingKeys: String, CodingKey {
        case promoted, uncategorized, reconciliation, closed, investments
        case newTransactions = "new_transactions"
        case accountsCreated = "accounts_created"
        case categoriesCreated = "categories_created"
        case perAccount = "per_account"
        case transfersUnpaired = "transfers_unpaired"
        case leftOpen = "left_open"
    }
}
