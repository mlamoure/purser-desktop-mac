import Foundation

/// The period the page is about, and from when a change to it counts.
public struct BudgetView: Hashable, Sendable {
    public enum Mode: String, Codable, Hashable, Sendable, CaseIterable {
        case month, year

        public var label: String { self == .month ? "Month" : "Year" }
    }

    /// Where a change applies from: the period on screen, or the budget's start.
    public enum ApplyFrom: Hashable, Sendable { case period, start }

    public var mode = Mode.month
    /// The first day of the month on screen, or of a month of the year on screen.
    public var month: LedgerDay
    /// The server's day.
    public var today: LedgerDay
    /// The first day the budget covers.
    public var startsOn: LedgerDay
    public var applyFrom = ApplyFrom.period

    public init(
        mode: Mode = .month, month: LedgerDay, today: LedgerDay, startsOn: LedgerDay,
        applyFrom: ApplyFrom = .period
    ) {
        self.mode = mode
        self.month = month.monthStart
        self.today = today
        self.startsOn = startsOn
        self.applyFrom = applyFrom
    }

    /// Whether this month, or this year, is on screen.
    public var isCurrent: Bool {
        month.year == today.year && (mode == .year || month.month == today.month)
    }

    /// The period as the server's reads name it: `2026-12`, or `2026`.
    public var period: String { String(month.iso.prefix(mode == .year ? 4 : 7)) }

    /// The page's month or year before or after this one. Nil past the years the server takes.
    public func moved(by steps: Int) -> LedgerDay? {
        month.adding(months: mode == .year ? steps * 12 : steps)
    }

    /// The first day a line can have: the budget's start, or January 1 of its year for a yearly one.
    public static func firstDay(_ period: BudgetPeriod, startsOn: LedgerDay) -> LedgerDay {
        period == .yearly ? startsOn.yearStart : startsOn
    }

    /// The day a change made on screen counts from. Nil for the current period, which the server
    /// dates itself. A monthly line changes from the month on screen, or from January when a year
    /// is; a yearly one from January 1; neither before the budget starts.
    public func effective(_ period: BudgetPeriod) -> LedgerDay? {
        let first = Self.firstDay(period, startsOn: startsOn)
        if applyFrom == .start { return first }
        if isCurrent { return nil }
        let day = mode == .year || period == .yearly ? month.yearStart : month
        return max(day, first)
    }

    /// The version a person sees and changes: the one that counts from the day the change would.
    public func shown(_ target: BudgetTarget) -> BudgetVersion {
        guard applyFrom == .period, let day = effective(target.period),
            let version = target.version(on: day), version.amount != nil
        else { return target.now }
        return version
    }

    /// Whether the line has an amount to change here. One that has ended since can still be changed
    /// in a month it covered.
    public func canEdit(_ target: BudgetTarget) -> Bool {
        shown(target).amount != nil && (!target.ended || effective(target.period) != nil)
    }
}

extension LedgerDay {
    var yearStart: LedgerDay { LedgerDay("\(iso.prefix(4))-01-01") ?? self }

    /// The first day of the month so many months later. Nil outside the years 1 to 9999.
    func adding(months: Int) -> LedgerDay? {
        let index = year * 12 + month - 1 + months
        guard index >= 12, index < 120_000 else { return nil }
        func padded(_ number: Int, _ width: Int) -> String {
            let digits = String(number)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        return LedgerDay("\(padded(index / 12, 4))-\(padded(index % 12 + 1, 2))-01")
    }
}
