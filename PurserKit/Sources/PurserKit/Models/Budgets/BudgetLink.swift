import Foundation

/// What a link to Budgets opens at: `?budget_id=…&period=2026-12`.
public struct BudgetLink: Hashable, Codable, Sendable {
    public struct Period: Hashable, Codable, Sendable {
        public let mode: BudgetView.Mode
        public let month: LedgerDay

        /// Takes `2026-12` and `2026`.
        public init?(_ text: String) {
            switch text.count {
            case 4: mode = .year
            case 7: mode = .month
            default: return nil
            }
            guard let month = LedgerDay(mode == .year ? "\(text)-01-01" : "\(text)-01") else {
                return nil
            }
            self.month = month
        }

        public var text: String { String(month.iso.prefix(mode == .year ? 4 : 7)) }
    }

    public var budget: String?
    public var period: Period?

    public init(budget: String? = nil, period: Period? = nil) {
        self.budget = budget
        self.period = period
    }
}
