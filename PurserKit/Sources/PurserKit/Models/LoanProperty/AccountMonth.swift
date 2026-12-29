import Foundation

extension AccountPageModel {
    /// Lists the whole month that a past day of a loan's payoff is in.
    public func showMonth(of day: LedgerDay) {
        var filters = filters
        if filters.view == .upcoming { filters.view = .all }
        filters.dates = DayRange(start: day.monthStart, end: day.monthEnd)
        self.filters = filters
    }
}
