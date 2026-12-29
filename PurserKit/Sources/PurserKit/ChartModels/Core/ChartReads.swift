/// The server's chart reads (server DESIGN.md, "Chart reads") as the app receives them. Each holds
/// every figure its chart shows, already worked out.
///
/// An amount is `Money` from arrival, so one that is no decimal fails the read. A kind that a newer
/// server adds reads as `other` and is not drawn.

/// A code from the server that may grow new values.
protocol OpenCode: RawRepresentable<String>, Decodable, Sendable {
    static var other: Self { get }
}

extension OpenCode {
    init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
}

struct DayValue: Decodable, Sendable {
    let date: LedgerDay
    let value: Money
}

// MARK: Balance

/// `GET /accounts/{id}/charts/balance`
struct BalanceRead: Decodable, Sendable {
    let currency: String
    /// A card or a loan: every value is what is owed.
    let owed: Bool
    let today: LedgerDay
    /// The window answered. Nil: no history was asked for.
    let history: String?
    /// The days ahead answered. Nil: no forecast.
    let forecast: Int?
    let method: String?
    let firstActivity: LedgerDay?
    let ranges: [String]
    let creditLimit: Money?
    let points: [Point]
    let markers: [Marker]
    let alerts: [Alert]
    let tiles: Tiles
    let footnote: Footnote?

    enum CodingKeys: String, CodingKey {
        case currency, owed, today, history, forecast, method, ranges, points, markers, alerts
        case tiles, footnote
        case firstActivity = "first_activity"
        case creditLimit = "credit_limit"
    }

    struct Point: Decodable, Sendable {
        let date: LedgerDay
        let value: Money
        /// False for history and for today's balance.
        let forecast: Bool
        /// A brokerage account's "Starting value plus money added" that day, and the gain over it.
        let putIn: Money?
        let gain: Money?
        /// The range an estimate leaves open.
        let low: Money?
        let high: Money?
        let events: [Event]?

        enum CodingKeys: String, CodingKey {
            case date, value, forecast, gain, low, high, events
            case putIn = "put_in"
        }
    }

    /// Something scheduled on a forecast day. Its amount has the ledger's sign, on a card too.
    struct Event: Decodable, Sendable {
        let label: String
        let amount: Money
        let overdue: Bool
        let basis: String?
        /// Nil on a transfer, which `label` names.
        let payee: String?
        let certainty: Certainty?

        struct Certainty: Decodable, Sendable {
            let amountEstimated: Bool

            enum CodingKeys: String, CodingKey { case amountEstimated = "amount_estimated" }
        }

        var isEstimate: Bool { certainty?.amountEstimated ?? false }
        /// Its payee, as the register names it.
        var name: String { payee ?? label }
        /// The description when it says something else, so that two schedules of one payee on one
        /// day are told apart.
        var detail: String? { payee == nil || payee == label ? nil : label }
    }

    struct Marker: Decodable, Sendable {
        enum Kind: String, OpenCode {
            case lowest, today, scheduled, other
            case mostOwed = "most_owed"
            case minimumBalance = "minimum_balance"
        }

        let kind: Kind
        let value: Money?
        /// The marked point's place in `points`.
        let index: Int?
    }

    struct Alert: Decodable, Sendable {
        enum Kind: String, OpenCode {
            case belowZero = "below_zero"
            case belowMinimum = "below_minimum"
            case overLimit = "over_limit"
            case other
        }

        let kind: Kind
        let date: LedgerDay
        /// Nil on `overLimit`, whose threshold is the read's `creditLimit`.
        let threshold: Money?
        /// Today's balance is past the line already.
        let opening: Bool
    }

    struct Tiles: Decodable, Sendable {
        let change: Money?
        /// Nil when the window opened at zero, and from 1,000%.
        let changePercent: Money?
        let opening: DayValue?
        let current: Money?
        let lowest: Lowest?
        let atEnd: DayValue?
        let gain: Money?

        enum CodingKeys: String, CodingKey {
            case change, opening, current, lowest, gain
            case changePercent = "change_pct"
            case atEnd = "at_end"
        }
    }

    struct Lowest: Decodable, Sendable {
        let date: LedgerDay
        let value: Money
        let forecast: Bool
        /// How far it is past the minimum or the limit. Nil when it is not.
        let belowMinimum: Money?
        let overLimit: Money?

        enum CodingKeys: String, CodingKey {
            case date, value, forecast
            case belowMinimum = "below_minimum"
            case overLimit = "over_limit"
        }
    }

    struct Footnote: Decodable, Sendable {
        let scheduledCount: Int
        /// Nothing is scheduled, so the forecast does not move.
        let flat: Bool
        let banded: Bool
        let couldDip: DayValue?

        enum CodingKeys: String, CodingKey {
            case flat, banded
            case scheduledCount = "scheduled_count"
            case couldDip = "could_dip"
        }
    }

    func marker(_ kind: Marker.Kind) -> Marker? { markers.first { $0.kind == kind } }
}

// MARK: Net worth

/// `GET /charts/net-worth`
struct NetWorthRead: Decodable, Sendable {
    let today: LedgerDay
    let range: String
    let ranges: [String]
    /// The ledger's first day. Nil: it has none.
    let historyStart: LedgerDay?
    let points: [DayValue]
    let tiles: Tiles

    enum CodingKeys: String, CodingKey {
        case today, range, ranges, points, tiles
        case historyStart = "history_start"
    }

    struct Tiles: Decodable, Sendable {
        let netWorth: Money
        let assets: Money
        /// Negative, as net worth adds it.
        let liabilities: Money
        let change: Money
        let changePercent: Money?

        enum CodingKeys: String, CodingKey {
            case assets, liabilities, change
            case netWorth = "net_worth"
            case changePercent = "change_pct"
        }
    }
}

// MARK: Spending

/// `GET /charts/spending`
struct SpendingRead: Decodable, Sendable {
    let start: LedgerDay
    let end: LedgerDay
    let previousStart: LedgerDay?
    let previousEnd: LedgerDay?
    let total: Money
    /// The largest first.
    let bars: [Bar]
    let everythingElse: Rest?
    let tiles: Tiles
    /// What corrects a balance and counts as no spending.
    let balanceAdjustments: Adjustments?

    enum CodingKeys: String, CodingKey {
        case start, end, total, bars, tiles
        case previousStart = "previous_start"
        case previousEnd = "previous_end"
        case everythingElse = "everything_else"
        case balanceAdjustments = "balance_adjustments"
    }

    struct Adjustments: Decodable, Sendable {
        let total: Money
        let transactionCount: Int

        enum CodingKeys: String, CodingKey {
            case total
            case transactionCount = "transaction_count"
        }
    }

    struct Bar: Decodable, Sendable {
        let key: String
        let name: String
        let hasChildren: Bool?
        let total: Money
        /// Whole percent. Nil when the period's total is not positive.
        let share: Int?
        let transactionCount: Int
        let previous: Money?
        let change: Money?

        enum CodingKeys: String, CodingKey {
            case key, name, total, previous, change
            case hasChildren = "has_children"
            case share = "share_pct"
            case transactionCount = "transaction_count"
        }
    }

    struct Rest: Decodable, Sendable {
        let total: Money
        let share: Int?

        enum CodingKeys: String, CodingKey {
            case total
            case share = "share_pct"
        }
    }

    struct Tiles: Decodable, Sendable {
        let spending: Money
        let income: Money
        let leftOver: Money
        let leftOverPercent: Int?
        let previous: Previous?

        enum CodingKeys: String, CodingKey {
            case spending, income, previous
            case leftOver = "left_over"
            case leftOverPercent = "left_over_pct"
        }
    }

    struct Previous: Decodable, Sendable {
        let spendingChange: Money
        let incomeChange: Money
        let leftOverChange: Money

        enum CodingKeys: String, CodingKey {
            case spendingChange = "spending_change"
            case incomeChange = "income_change"
            case leftOverChange = "left_over_change"
        }
    }
}

// MARK: Budget

/// `GET /budgets/{id}/charts/actual`
struct BudgetRead: Decodable, Sendable {
    let start: LedgerDay
    let end: LedgerDay
    let groups: [Group]
    let counts: Counts
    let legend: Legend

    struct Group: Decodable, Sendable {
        let label: String
        let bars: [Bar]
    }

    struct Bar: Decodable, Sendable {
        let category: String
        let name: String
        let kind: String
        let budget: Money
        let actual: Money
        let scheduledRemaining: Money?
        /// Where spending would be at an even pace.
        let expectedToDate: Money?
        let state: String

        enum CodingKeys: String, CodingKey {
            case category, name, kind, budget, actual, state
            case scheduledRemaining = "scheduled_remaining"
            case expectedToDate = "expected_to_date"
        }
    }

    struct Counts: Decodable, Sendable {
        let bars: Int
        let over: Int
        let projectedOver: Int

        enum CodingKeys: String, CodingKey {
            case bars, over
            case projectedOver = "projected_over"
        }
    }

    /// What the bars show besides budget and actual.
    struct Legend: Decodable, Sendable {
        let scheduled: Bool
        let paced: Bool
    }
}
