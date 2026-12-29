import Foundation

/// The account a register is of, as `GET /accounts/{id}` sends it: what the page shows above the
/// rows.
public struct RegisterAccount: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let path: String
    public let type: String
    public let currency: String
    /// Everything recorded, the days ahead included.
    public let balance: Money?
    public let balanceMethod: String?
    public let balanceAsOf: LedgerDay?
    /// A brokerage account's cash.
    public let postingsBalance: Money?
    public let todayBalance: Money?
    public let feedProvider: String?
    public let connectionID: String?
    public let holdingsSource: String?
    public let investmentKind: String?
    public let taxTreatment: String?
    public let minimumBalance: Money?
    public let creditLimit: Money?
    public let statementCloseDay: Int?
    public let isHidden: Bool
    public let isClosed: Bool
    public let snapshot: BankSnapshot?

    enum CodingKeys: String, CodingKey {
        case id, name, path, type, currency, balance
        case balanceMethod = "balance_method"
        case balanceAsOf = "balance_as_of"
        case postingsBalance = "postings_balance"
        case todayBalance = "today_balance"
        case feedProvider = "feed_provider"
        case connectionID = "connection_id"
        case holdingsSource = "holdings_source"
        case investmentKind = "investment_kind"
        case taxTreatment = "tax_treatment"
        case minimumBalance = "min_balance"
        case creditLimit = "credit_limit"
        case statementCloseDay = "statement_close_day"
        case hiddenAt = "hidden_at"
        case closedAt = "closed_at"
        case snapshot = "bank_snapshot"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String? {
            try values.decodeIfPresent(String.self, forKey: key)
        }
        func money(_ key: CodingKeys) throws -> Money? {
            try values.decodeIfPresent(Money.self, forKey: key)
        }
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        path = try values.decode(String.self, forKey: .path)
        type = try values.decode(String.self, forKey: .type)
        currency = try values.decode(String.self, forKey: .currency)
        balance = try money(.balance)
        balanceMethod = try text(.balanceMethod)
        balanceAsOf = try text(.balanceAsOf).flatMap { LedgerDay(String($0.prefix(10))) }
        postingsBalance = try money(.postingsBalance)
        todayBalance = try money(.todayBalance)
        feedProvider = try text(.feedProvider)
        connectionID = try text(.connectionID)
        holdingsSource = try text(.holdingsSource)
        investmentKind = try text(.investmentKind)
        taxTreatment = try text(.taxTreatment)
        minimumBalance = try money(.minimumBalance)
        creditLimit = try money(.creditLimit)
        statementCloseDay = try values.decodeIfPresent(Int.self, forKey: .statementCloseDay)
        isHidden = try text(.hiddenAt) != nil
        isClosed = try text(.closedAt) != nil
        snapshot = try values.decodeIfPresent(BankSnapshot.self, forKey: .snapshot)
    }

    /// A bank connection fills it. Nothing else says so: marks and figures exist without one.
    public var hasFeed: Bool { feedProvider != nil }

    /// The register's own figures: beside the bank's, or alone.
    public var figures: BankSnapshot.Figures? { snapshot?.comparison ?? snapshot?.registerBalance }
}

/// The bank's last word on an account and the server's comparison with it.
public struct BankSnapshot: Decodable, Hashable, Sendable {
    /// The server has worked every one of them out.
    public struct Figures: Decodable, Hashable, Sendable {
        public let purserBalance: Money
        public let clearedBalance: Money
        public let pendingCount: Int
        public let pendingTotal: Money
        /// Rows in today's balance that the bank's balance does not have.
        public let unclearedCount: Int
        public let unclearedTotal: Money
        /// Rows the Not Cleared view lists.
        public let notClearedCount: Int
        public let notClearedTotal: Money
        /// Only beside a bank's balance: the Purser balance less that one.
        public let difference: Money?
        /// The part no transaction explains.
        public let unexplained: Money?
        public let cashBalance: Money?
        public let holdingsValue: Money?

        enum CodingKeys: String, CodingKey {
            case difference
            case purserBalance = "purser_balance"
            case clearedBalance = "cleared_balance"
            case pendingCount = "pending_at_bank_count"
            case pendingTotal = "pending_at_bank_total"
            case unclearedCount = "uncleared_count"
            case unclearedTotal = "uncleared_total"
            case notClearedCount = "not_cleared_count"
            case notClearedTotal = "not_cleared_total"
            case unexplained = "unexplained_difference"
            case cashBalance = "cash_balance"
            case holdingsValue = "holdings_value"
        }
    }

    public let status: String
    public let balance: Money?
    public let balanceAt: String?
    public let balanceDate: String?
    public let availableBalance: Money?
    /// The bank's own, which may differ from the account's.
    public let currency: String?
    public let freshness: String?
    public let ageDays: Int?
    public let comparison: Figures?
    public let comparisonUnavailable: String?
    public let registerBalance: Figures?

    enum CodingKeys: String, CodingKey {
        case status, balance, currency, freshness, comparison
        case balanceAt = "balance_at"
        case balanceDate = "balance_date"
        case availableBalance = "available_balance"
        case ageDays = "age_days"
        case comparisonUnavailable = "comparison_unavailable"
        case registerBalance = "register_balance"
    }

    var isStale: Bool { freshness == "stale" }

    /// The day the bank's balance is of, as the bank wrote it.
    var day: LedgerDay? { (balanceAt ?? balanceDate).flatMap { LedgerDay(String($0.prefix(10))) } }
}
