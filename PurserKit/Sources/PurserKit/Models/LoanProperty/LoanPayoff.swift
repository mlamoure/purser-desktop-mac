import Foundation

/// How a loan is paid off, as `GET /accounts/{id}/payoff` answers it: what was recorded, and what
/// follows from the terms, the payment schedule and a what-if. Every figure is the server's.
public struct LoanPayoff: Decodable, Hashable, Sendable {
    public struct Property: Decodable, Hashable, Sendable {
        public let id: String
        public let name: String
    }

    public struct Point: Decodable, Hashable, Sendable {
        public let date: LedgerDay
        public let owed: Money
        /// Since the loan began.
        public let interest: Money

        enum CodingKeys: String, CodingKey {
            case date
            case owed = "balance_owed"
            case interest = "cumulative_interest"
        }
    }

    public struct Balloon: Decodable, Hashable, Sendable {
        public let date: LedgerDay
        public let amount: Money
    }

    public struct Curve: Decodable, Hashable, Sendable {
        public let points: [Point]
        public let payoff: LedgerDay?
        public let interestToPay: Money?
        public let balloon: Balloon?

        enum CodingKeys: String, CodingKey {
            case points, balloon
            case payoff = "projected_payoff_on"
            case interestToPay = "interest_still_to_pay"
        }
    }

    public struct Curves: Decodable, Hashable, Sendable {
        public let required: Curve
        public let scheduled: Curve
        public let original: Curve
        public let whatIf: Curve?

        enum CodingKeys: String, CodingKey {
            case required, scheduled, original
            case whatIf = "what_if"
        }
    }

    public struct Comparison: Decodable, Hashable, Sendable {
        public let kind: String
        public let paid: Money?
        public let grows: Bool
        public let payoff: LedgerDay?
        public let interestToPay: Money?
        public let monthsSooner: Int?
        public let interestLess: Money?

        enum CodingKeys: String, CodingKey {
            case kind
            case paid = "paid_per_period"
            case grows = "balance_grows"
            case payoff = "projected_payoff_on"
            case interestToPay = "interest_still_to_pay"
            case monthsSooner = "months_sooner"
            case interestLess = "interest_less"
        }
    }

    /// What a what-if comes to, against the schedule.
    public struct Scenario: Decodable, Hashable, Sendable {
        public let onceAmount: Money?
        public let monthsSooner: Int?
        public let interestLess: Money?

        enum CodingKeys: String, CodingKey {
            case onceAmount = "once_amount"
            case monthsSooner = "months_sooner"
            case interestLess = "interest_less"
        }
    }

    public let account: String
    public let currency: String
    public let asOf: LedgerDay
    public let owed: Money
    /// Percent a year.
    public let rate: String
    public let rateType: String
    public let started: LedgerDay
    public let term: Int
    public let frequency: String
    public let securedBy: Property?
    public let scheduledPayment: Money?
    public let scheduledCadence: String?
    public let requiredPayment: Money?
    public let nextDue: LedgerDay?
    public let nextDueAmount: Money?
    public let nextRateChange: LedgerDay?
    public let interestOnlyUntil: LedgerDay?
    public let assumesNoDraws: Bool
    public let year: Int
    public let interestPaid: Money
    public let interestPaidThisYear: Money
    public let interestToPay: Money?
    public let interestSaved: Money?
    public let payoff: LedgerDay?
    public let originalPayoff: LedgerDay?
    /// If the rate rises to its caps.
    public let cappedPayoff: LedgerDay?
    public let hasSchedule: Bool
    public let history: [Point]
    public let curves: Curves
    public let comparison: [Comparison]
    public let whatIf: Scenario?

    enum CodingKeys: String, CodingKey {
        case currency, year, history, curves, comparison
        case account = "account_id"
        case asOf = "as_of"
        case owed = "balance_owed"
        case rate = "current_annual_rate"
        case rateType = "rate_type"
        case started = "started_on"
        case term = "term_months"
        case frequency = "payment_frequency"
        case securedBy = "secured_by"
        case scheduledPayment = "scheduled_payment"
        case scheduledCadence = "scheduled_cadence"
        case requiredPayment = "required_payment"
        case nextDue = "next_due_on"
        case nextDueAmount = "next_due_amount"
        case nextRateChange = "next_rate_change_on"
        case interestOnlyUntil = "interest_only_until"
        case assumesNoDraws = "assumes_no_draws"
        case interestPaid = "interest_paid_to_date"
        case interestPaidThisYear = "interest_paid_ytd"
        case interestToPay = "interest_still_to_pay"
        case interestSaved = "lifetime_interest_saved"
        case payoff = "projected_payoff_on"
        case originalPayoff = "original_payoff_on"
        case cappedPayoff = "caps_payoff_on"
        case hasSchedule = "has_payment_schedule"
        case whatIf = "what_if"
    }

    public var isAdjustable: Bool { rateType == "adjustable" }
}
