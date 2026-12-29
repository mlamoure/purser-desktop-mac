import Foundation

/// Everything the Account menu can change about an account, as the server keeps it.
public struct AccountSettings: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let path: String
    public let type: String
    public let currency: String
    public let description: String?
    public let balance: Money?
    /// The sum of its transactions: what closing it has to bring to zero.
    public let postingsBalance: Money?
    /// The code of the service that brings its transactions. Only this says that it has a bank
    /// feed: marks and figures exist without one.
    public let feedProvider: String?
    public let isHidden: Bool
    public let isClosed: Bool
    public let isFavorite: Bool
    public let minimumBalance: Money?
    public let creditLimit: Money?
    public let statementDay: Int?
    public let kind: String?
    public let group: String?
    public let taxType: String?
    public let lotMethod: String
    public let holdingsSource: String
    public let keepsCashInStep: Bool
    public let feedBalanceIsCash: Bool
    public let flipsSign: Bool
    public let feedStart: LedgerDay?
    public let costBasis: String
    /// Which balance the drift check compares. Nil lets Purser decide.
    public let driftBasis: String?
    public let securedBy: String?
    public let lastReconciled: LedgerDay?

    enum CodingKeys: String, CodingKey {
        case id, name, path, type, currency, description, balance
        case postingsBalance = "postings_balance"
        case feedProvider = "feed_provider"
        case hiddenAt = "hidden_at"
        case closedAt = "closed_at"
        case favoriteAt = "favorite_at"
        case minimumBalance = "min_balance"
        case creditLimit = "credit_limit"
        case statementDay = "statement_close_day"
        case kind = "investment_kind"
        case group = "investment_group"
        case taxType = "tax_treatment"
        case lotMethod = "lot_method"
        case holdingsSource = "holdings_source"
        case keepsCashInStep = "balance_true_up"
        case feedBalanceIsCash = "feed_balance_is_cash"
        case flipsSign = "feed_invert"
        case feedStart = "feed_start"
        case costBasis = "feed_cost_basis"
        case driftBasis = "drift_basis_override"
        case securedBy = "secured_by_id"
        case lastReconciled = "last_reconciled_on"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String? {
            try values.decodeIfPresent(String.self, forKey: key)
        }
        func money(_ key: CodingKeys) throws -> Money? {
            try values.decodeIfPresent(Money.self, forKey: key)
        }
        func flag(_ key: CodingKeys) throws -> Bool {
            try values.decodeIfPresent(Bool.self, forKey: key) ?? false
        }
        func day(_ key: CodingKeys) throws -> LedgerDay? {
            try text(key).flatMap { LedgerDay(String($0.prefix(10))) }
        }
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        path = try values.decode(String.self, forKey: .path)
        type = try values.decode(String.self, forKey: .type)
        currency = try values.decode(String.self, forKey: .currency)
        description = try text(.description)
        balance = try money(.balance)
        postingsBalance = try money(.postingsBalance)
        feedProvider = try text(.feedProvider)
        isHidden = try text(.hiddenAt) != nil
        isClosed = try text(.closedAt) != nil
        isFavorite = try text(.favoriteAt) != nil
        minimumBalance = try money(.minimumBalance)
        creditLimit = try money(.creditLimit)
        statementDay = try values.decodeIfPresent(Int.self, forKey: .statementDay)
        kind = try text(.kind)
        group = try text(.group)
        taxType = try text(.taxType)
        lotMethod = try text(.lotMethod) ?? "fifo"
        holdingsSource = try text(.holdingsSource) ?? "feed"
        keepsCashInStep = try flag(.keepsCashInStep)
        feedBalanceIsCash = try flag(.feedBalanceIsCash)
        flipsSign = try flag(.flipsSign)
        feedStart = try day(.feedStart)
        costBasis = try text(.costBasis) ?? "total"
        driftBasis = try text(.driftBasis)
        securedBy = try text(.securedBy)
        lastReconciled = try day(.lastReconciled)
    }

    public var hasFeed: Bool { feedProvider != nil }

    /// What feeds it, by name. An account without a feed gets one from the usual service.
    public func feedName(_ values: Values) -> String {
        values.choice(.bankProvider, feedProvider ?? "simplefin")
    }

    /// Money that is spent from: these three types work the same way.
    public static let everydayTypes = ["checking", "savings", "cash"]
    var isEveryday: Bool { Self.everydayTypes.contains(type) }
    var isCard: Bool { type == "credit_card" }
    public var isBrokerage: Bool { type == "brokerage" }
    /// Its balance is the sum of transactions that a bank or a statement also lists.
    public var clears: Bool { isEveryday || isCard }
}
