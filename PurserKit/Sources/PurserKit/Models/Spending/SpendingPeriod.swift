/// Which days a report covers. A preset moves with the ledger's day; `custom` stays.
public enum SpendingPeriod: Hashable, Sendable {
    case thisMonth, lastMonth, thisQuarter, thisYear, last12Months
    case custom(LedgerDay, LedgerDay)

    public static let presets: [SpendingPeriod] = [
        .thisMonth, .lastMonth, .thisQuarter, .thisYear, .last12Months,
    ]

    /// Both days counted. Nil unless the first is not after the last.
    public static func custom(from start: LedgerDay, to end: LedgerDay) -> SpendingPeriod? {
        start <= end ? .custom(start, end) : nil
    }

    public var isCustom: Bool { if case .custom = self { true } else { false } }

    public var label: String {
        switch self {
        case .thisMonth: "This Month"
        case .lastMonth: "Last Month"
        case .thisQuarter: "This Quarter"
        case .thisYear: "This Year"
        case .last12Months: "Last 12 Months"
        case .custom: "Custom Dates"
        }
    }

    /// Its name in the web's address.
    var webName: String {
        switch self {
        case .thisMonth: "this-month"
        case .lastMonth: "last-month"
        case .thisQuarter: "this-quarter"
        case .thisYear: "this-year"
        case .last12Months: "last-12-months"
        case .custom: "custom"
        }
    }

    /// The period of the web's address. An unknown one, or custom dates that are none, is this
    /// month, as on the web.
    init(webName: String?, start: String?, end: String?) {
        self = Self.presets.first { $0.webName == webName } ?? .thisMonth
        if webName == "custom", let start = start.flatMap(LedgerDay.init),
            let end = end.flatMap(LedgerDay.init), let custom = Self.custom(from: start, to: end)
        {
            self = custom
        }
    }

    /// The month of `day`: this month and last month by name, any other by its dates.
    public static func month(of day: LedgerDay, today: LedgerDay) -> SpendingPeriod {
        let first = day.monthStart
        if first == today.monthStart { return .thisMonth }
        if first == today.firstOfMonth(-1) { return .lastMonth }
        return .custom(first, day.monthEnd)
    }

    /// The days it covers when the ledger's day is `today`.
    public func range(today: LedgerDay) -> SpendingRange {
        let first = today.monthStart
        func ending(today months: Int, back: Int) -> SpendingRange {
            SpendingRange(start: today.firstOfMonth(-back) ?? first, end: today, months: months)
        }
        switch self {
        case .thisMonth: return ending(today: 1, back: 0)
        case .lastMonth:
            let last = first.adding(days: -1)
            return SpendingRange(start: last.monthStart, end: last, months: 1)
        case .thisQuarter: return ending(today: 3, back: (today.month - 1) % 3)
        case .thisYear: return ending(today: 12, back: today.month - 1)
        case .last12Months: return ending(today: 12, back: 11)
        case .custom(let start, let end):
            // Whole months compare with as many months before; any other days with as many days.
            let isWhole = start.day == 1 && end == end.monthEnd
            return SpendingRange(
                start: start, end: end, months: isWhole ? start.months(through: end) : nil)
        }
    }
}

/// The days a report covers, both ends counted, and the days it is compared with.
public struct SpendingRange: Hashable, Sendable {
    public let start: LedgerDay
    public let end: LedgerDay
    /// The period before, of the same length. Nil before the calendar's first year.
    public let previous: ClosedRange<LedgerDay>?

    /// `months` is how far back the period before is; without it, as many days as this one has.
    init(start: LedgerDay, end: LedgerDay, months: Int?) {
        self.start = start
        self.end = end
        if let months {
            previous = Self.moved(start, end, by: -months)
        } else {
            let days = end.ordinal - start.ordinal + 1
            let from = start.adding(days: -days)
            previous = from.year > 0 ? from...start.adding(days: -1) : nil
        }
    }

    /// Both days by whole months. The last day of a month stays the last day.
    private static func moved(_ start: LedgerDay, _ end: LedgerDay, by months: Int)
        -> ClosedRange<LedgerDay>?
    {
        guard let first = start.firstOfMonth(months), let last = end.firstOfMonth(months) else {
            return nil
        }
        let from = first.adding(days: min(start.day, first.monthEnd.day) - 1)
        let day = end == end.monthEnd ? last.monthEnd.day : min(end.day, last.monthEnd.day)
        return from...last.adding(days: day - 1)
    }

    /// The period one step back or forward. One that starts on the first of a month moves by its
    /// months, so that "this month" steps back to all of last month; any other by its days. It
    /// stops at `today`: nil when there is nothing further. A step that lands on a preset is it.
    public func step(forward: Bool, today: LedgerDay) -> SpendingPeriod? {
        let from: LedgerDay
        var to: LedgerDay
        if start.day == 1, end == end.monthEnd || end == today {
            let months = start.months(through: end)
            guard let first = start.firstOfMonth(forward ? months : -months),
                let last = first.firstOfMonth(months - 1)
            else { return nil }
            (from, to) = (first, last.monthEnd)
        } else {
            let days = (end.ordinal - start.ordinal + 1) * (forward ? 1 : -1)
            (from, to) = (start.adding(days: days), end.adding(days: days))
        }
        guard from <= today, from.year > 0 else { return nil }
        to = min(to, today)
        let preset = SpendingPeriod.presets.first {
            let range = $0.range(today: today)
            return range.start == from && range.end == to
        }
        return preset ?? .custom(from, to)
    }

    /// The first days of the months the chart shows: the twelve that end with the period, or every
    /// month of a longer one, at most as many as the server gives.
    public var chartMonths: [LedgerDay] {
        let count = min(max(start.months(through: end), 12), Self.mostMonths)
        return (0..<count).compactMap { end.firstOfMonth($0 - count + 1) }
    }

    static let mostMonths = 200

    /// Whether a month, by its first day, is one of the period's.
    func covers(month: LedgerDay) -> Bool {
        start.monthStart <= month && month <= end
    }
}

extension LedgerDay {
    var monthEnd: LedgerDay { monthStart.adding(days: 31).monthStart.adding(days: -1) }

    /// The first day of the month `months` later, or earlier when negative. Nil outside the years
    /// 1 to 9999.
    func firstOfMonth(_ months: Int) -> LedgerDay? {
        let index = year * 12 + month - 1 + months
        guard (12..<120_000).contains(index) else { return nil }
        func padded(_ number: Int, _ width: Int) -> String {
            String(String(number + 100_000).suffix(width))
        }
        return LedgerDay("\(padded(index / 12, 4))-\(padded(index % 12 + 1, 2))-01")
    }

    /// How many months a period from this day through `end` touches.
    func months(through end: LedgerDay) -> Int {
        (end.year - year) * 12 + end.month - month + 1
    }
}
