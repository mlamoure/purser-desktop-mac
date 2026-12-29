import Foundation

// What the server says of budgets, as the page reads it. Every figure is the server's.

/// A budget as the list has it.
public struct Budget: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let notes: String?
    public let startsOn: LedgerDay
    public let isActive: Bool
    public let archivedAt: String?

    public var isArchived: Bool { archivedAt != nil }

    enum CodingKeys: String, CodingKey {
        case id, name, notes
        case startsOn = "starts_on"
        case isActive = "is_active"
        case archivedAt = "archived_at"
    }
}

public enum BudgetPeriod: String, Codable, Hashable, Sendable, CaseIterable {
    case monthly, yearly

    public var label: String { self == .monthly ? "Monthly" : "Yearly" }
}

/// What a line is set to from a day on. Without an amount it ends that day.
public struct BudgetVersion: Decodable, Hashable, Sendable {
    public let effectiveFrom: LedgerDay
    public let period: BudgetPeriod
    public let amount: Money?
    /// Twelve amounts, January first; a month without one uses `amount`.
    public let monthAmounts: [Money?]?

    enum CodingKeys: String, CodingKey {
        case period, amount
        case effectiveFrom = "effective_from"
        case monthAmounts = "month_amounts"
    }
}

/// A line as the budget has it: the version that counts now, and all of them.
public struct BudgetTarget: Decodable, Hashable, Sendable {
    public let category: String
    public let ended: Bool
    public let now: BudgetVersion
    /// Oldest first.
    public let versions: [BudgetVersion]

    public var period: BudgetPeriod { now.period }

    public init(category: String, ended: Bool, now: BudgetVersion, versions: [BudgetVersion]) {
        self.category = category
        self.ended = ended
        self.now = now
        self.versions = versions.sorted { $0.effectiveFrom < $1.effectiveFrom }
    }

    private enum CodingKeys: String, CodingKey { case category, ended, versions }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let now = try BudgetVersion(from: decoder)
        self.init(
            category: try container.decode(String.self, forKey: .category),
            ended: try container.decode(Bool.self, forKey: .ended), now: now,
            versions: try container.decodeIfPresent([BudgetVersion].self, forKey: .versions)
                ?? [now])
    }

    /// The version that counts on a day. Nil before the first.
    public func version(on day: LedgerDay) -> BudgetVersion? {
        versions.last { $0.effectiveFrom <= day }
    }
}

/// A budget with every version of its lines: `GET /budgets/{id}?history=true`.
public struct BudgetDetail: Decodable, Hashable, Sendable {
    public let budget: Budget
    /// By category. Lines that have not started yet are among them.
    public let targets: [String: BudgetTarget]

    private enum CodingKeys: String, CodingKey {
        case lines
        case upcoming = "upcoming_lines"
    }

    public init(from decoder: any Decoder) throws {
        budget = try Budget(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let upcoming =
            try container.decodeIfPresent([BudgetTarget].self, forKey: .upcoming) ?? []
        let lines = try container.decode([BudgetTarget].self, forKey: .lines)
        targets = Dictionary((upcoming + lines).map { ($0.category, $0) }) { $1 }
    }
}

public enum BudgetKind: String, Decodable, Hashable, Sendable { case expense, income }

public struct BudgetFigures: Decodable, Hashable, Sendable {
    public let budget: Money
    public let actual: Money
    public let variance: Money
}

/// A line against what was spent or received.
public struct BudgetStatusLine: Decodable, Hashable, Sendable {
    public struct YearToDate: Decodable, Hashable, Sendable {
        public let variance: Money
    }

    public let category: String
    public let kind: BudgetKind
    public let period: BudgetPeriod
    /// The line this one is a part of.
    public var parent: String?
    public var carvedFrom: String?
    public var carvedOut: [String]?
    public var coveredFrom: LedgerDay?
    public var coveredTo: LedgerDay?
    public let budget: Money
    public let actual: Money
    public let left: Money
    public var perDay: Money?
    public let state: String
    public var yearToDate: YearToDate?
    public var everythingElse: BudgetFigures?

    enum CodingKeys: String, CodingKey {
        case category, kind, period, parent, budget, actual, left, state
        case carvedFrom = "carved_from"
        case carvedOut = "carved_out"
        case coveredFrom = "covered_from"
        case coveredTo = "covered_to"
        case perDay = "per_day"
        case yearToDate = "ytd"
        case everythingElse = "everything_else"
    }
}

/// A budget against a month or a year: `GET /budgets/{id}/status`.
public struct BudgetStatus: Decodable, Hashable, Sendable {
    public struct Side: Decodable, Hashable, Sendable {
        public let budget: Money
        public let actual: Money
        public let left: Money
        public let scheduledRemaining: Money?
        public let daysRemaining: Int?
        public let perDay: Money?

        enum CodingKeys: String, CodingKey {
            case budget, actual, left
            case scheduledRemaining = "scheduled_remaining"
            case daysRemaining = "days_remaining"
            case perDay = "per_day"
        }
    }

    public struct Totals: Decodable, Hashable, Sendable {
        public let income: Side
        public let expense: Side
    }

    public struct Unbudgeted: Decodable, Hashable, Sendable {
        public struct Part: Decodable, Hashable, Sendable {
            public let category: String
            public let actual: Money
        }

        public let total: Money
        public let categories: [Part]
        public let count: Int

        enum CodingKeys: String, CodingKey {
            case total, categories
            case count = "category_count"
        }
    }

    public struct Adjustments: Decodable, Hashable, Sendable {
        public let total: Money
        public let count: Int

        enum CodingKeys: String, CodingKey {
            case total
            case count = "transaction_count"
        }
    }

    /// The lines under one add up to more than it has.
    public struct Warning: Decodable, Hashable, Sendable {
        public let category: String
        public let budget: Money
        public let allocated: Money
    }

    public struct Header: Decodable, Hashable, Sendable { public let id: String }

    public let budget: Header
    public let start: LedgerDay
    public let end: LedgerDay
    /// The period is under way, so what is still to come counts.
    public let paced: Bool
    public let lines: [BudgetStatusLine]
    public let yearlyLines: [BudgetStatusLine]
    public let totals: Totals
    public let unbudgeted: Unbudgeted
    public let adjustments: Adjustments?
    public let warnings: [Warning]

    enum CodingKeys: String, CodingKey {
        case budget, start, end, paced, lines, totals, unbudgeted, warnings
        case yearlyLines = "yearly_lines"
        case adjustments = "balance_adjustments"
    }
}
