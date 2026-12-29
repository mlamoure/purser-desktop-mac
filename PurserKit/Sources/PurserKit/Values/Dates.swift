import Foundation

extension Values {
    public enum DayStyle: Hashable, Sendable {
        /// `Dec 24, 2026`
        case medium
        /// `December 24, 2026`
        case long
        /// `Dec 24`, where the year is plain
        case monthAndDay
        /// `Dec 24` in the year of the given day, `Dec 24, 2025` in another
        case inYear(of: LedgerDay)
    }

    /// A calendar day. It has no time zone, so none can move it to the day before.
    public func day(_ day: LedgerDay?, _ style: DayStyle = .medium) -> String {
        guard let day else { return Self.missing }
        switch style {
        case .medium: return day.start.formatted(dayFormat(.abbreviated))
        case .long: return day.start.formatted(dayFormat(.long))
        case .monthAndDay: return day.start.formatted(dayFormat().month(.abbreviated).day())
        case .inYear(let today):
            return self.day(day, day.year == today.year ? .monthAndDay : .medium)
        }
    }

    /// `December 2026`; `Dec` on a chart's axis.
    public func month(_ day: LedgerDay, short: Bool = false, year: Bool = true) -> String {
        let format = dayFormat().month(short ? .abbreviated : .wide)
        return day.start.formatted(year ? format.year() : format)
    }

    /// `December 2026` for a whole month, `December 24, 2026` for a day, else `December 1 to 24,
    /// 2026`. Leaves out the year where both ends are in the year of `today`.
    public func period(_ start: LedgerDay, _ end: LedgerDay) -> String {
        period(start, end, today: nil)
    }

    public func period(_ start: LedgerDay, _ end: LedgerDay, today: LedgerDay?) -> String {
        let plain = today.map { $0.year == start.year && $0.year == end.year } ?? false
        if start.monthStart == start, end.monthStart == start, end.adding(days: 1).day == 1 {
            return month(start, year: !plain)
        }
        if start == end {
            return plain
                ? start.start.formatted(dayFormat().month(.wide).day()) : day(start, .long)
        }
        guard start < end else { return "\(day(start)) to \(day(end))" }
        let format = Date.IntervalFormatStyle(
            locale: locale, calendar: calendar(.gmt), timeZone: .gmt
        ).month(.wide).day()
        let text = (start.start..<end.start).formatted(plain ? format : format.year())
        // The system writes "1 – 24". The web's word for it reads better aloud, in English.
        guard locale.language.languageCode == .english else { return text }
        return text.replacing(/\s*–\s*/, with: " to ")
    }

    /// The period before, as in "$46.30 more than November": its month, its year, or "the period
    /// before".
    public func previousPeriod(_ start: LedgerDay, _ end: LedgerDay, today: LedgerDay) -> String {
        if start.monthStart == end.monthStart {
            return month(start, year: start.year != today.year)
        }
        if start.year == end.year, start.month == 1, start.day == 1 {
            return start.start.formatted(dayFormat().year())
        }
        return "the period before"
    }

    /// A stretch of days with an open end or none: `From Dec 1, 2026`.
    public func range(_ range: DayRange) -> String {
        switch (range.start, range.end) {
        case (let start?, let end?): period(start, end)
        case (let start?, nil): "From \(day(start))"
        case (nil, let end?): "Through \(day(end))"
        case (nil, nil): "Any date"
        }
    }

    // MARK: Moments

    /// A moment on the household's clock: `Dec 19, 2026 at 6:30 AM`.
    public func time(_ moment: Date?) -> String {
        guard let moment else { return Self.missing }
        return moment.formatted(format(.abbreviated, .shortened))
    }

    /// `Today 9:42 PM`, or `Dec 19 at 6:30 AM` this year.
    public func time(_ moment: Date?, now: Date) -> String {
        guard let moment else { return Self.missing }
        let calendar = calendar(timeZone)
        if calendar.isDate(moment, inSameDayAs: now) {
            return "Today \(moment.formatted(format(.omitted, .shortened)))"
        }
        guard calendar.isDate(moment, equalTo: now, toGranularity: .year) else {
            return time(moment)
        }
        return moment.formatted(format().month(.abbreviated).day().hour().minute())
    }

    /// `just now`, `14 minutes ago`, `yesterday`. A moment ahead of `now` is a clock out of step.
    public func relative(_ moment: Date?, now: Date) -> String {
        guard let moment else { return Self.missing }
        let seconds = Int(now.timeIntervalSince(moment).rounded())
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.dateTimeStyle = .named
        for (unit, size) in Self.spans where seconds >= size {
            var ago = DateComponents()
            ago.setValue(-(seconds / size), for: unit)
            return formatter.localizedString(from: ago)
        }
        return "just now"
    }

    /// Where it matters how recent it is: `Today 6:02 AM · 5 minutes ago`.
    public func timeAndAge(_ moment: Date?, now: Date) -> String {
        guard moment != nil else { return Self.missing }
        return "\(time(moment, now: now)) · \(relative(moment, now: now))"
    }

    private static let spans: [(Calendar.Component, Int)] = [
        (.year, 365 * 86_400), (.month, 30 * 86_400), (.weekOfMonth, 7 * 86_400),
        (.day, 86_400), (.hour, 3_600), (.minute, 60),
    ]

    // MARK: Formats

    /// The ledger's calendar, in the region's words and with its first day of the week. A ledger
    /// month is a Gregorian one, whatever calendar the Mac shows.
    public func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.timeZone = zone
        return calendar
    }

    private func dayFormat(_ date: Date.FormatStyle.DateStyle? = nil) -> Date.FormatStyle {
        Date.FormatStyle(
            date: date, time: date == nil ? nil : .omitted, locale: locale,
            calendar: calendar(.gmt), timeZone: .gmt)
    }

    private func format(
        _ date: Date.FormatStyle.DateStyle? = nil, _ time: Date.FormatStyle.TimeStyle? = nil
    ) -> Date.FormatStyle {
        Date.FormatStyle(
            date: date, time: time, locale: locale, calendar: calendar(timeZone),
            timeZone: timeZone)
    }
}

extension LedgerDay {
    /// The day's first moment in UTC, for the system's formatters and date fields, which must use
    /// UTC too.
    public var start: Date { Date(timeIntervalSince1970: TimeInterval(ordinal) * 86_400) }

    /// The reverse of `start`.
    public init(start: Date) {
        let days = Int((start.timeIntervalSince1970 / 86_400).rounded(.down))
        self = LedgerDay.epoch.adding(days: days)
    }

    /// The day a moment falls on in a time zone.
    public init(_ moment: Date, in zone: TimeZone) {
        let offset = TimeInterval(zone.secondsFromGMT(for: moment))
        self.init(start: moment.addingTimeInterval(offset))
    }

    private static let epoch = LedgerDay("1970-01-01")!
}

/// The days a list or a report covers. Either end may be open.
public struct DayRange: Hashable, Codable, Sendable {
    public var start: LedgerDay?
    public var end: LedgerDay?

    public init(start: LedgerDay? = nil, end: LedgerDay? = nil) {
        self.start = start
        self.end = end
    }

    public var isAny: Bool { start == nil && end == nil }

    /// What is wrong with it, in words. `whole` asks for both ends.
    public func problem(whole: Bool = false) -> String? {
        if whole, start == nil || end == nil { return "Choose both a start and an end date." }
        if let start, let end, end < start {
            return "The start date must be on or before the end date."
        }
        return nil
    }
}
