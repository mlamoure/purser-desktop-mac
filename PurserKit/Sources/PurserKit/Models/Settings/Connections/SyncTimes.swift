import Foundation

/// When Purser asks the banks for what is new.
public struct SyncTimes: Hashable, Sendable {
    public enum Preset: String, Hashable, Sendable, CaseIterable, Identifiable {
        case hourly
        case everySixHours = "every_6h"
        case everyTwelveHours = "every_12h"
        case daily

        public var id: String { rawValue }
    }

    public var preset: Preset
    /// The daily sync's time on the household's clock.
    public var hour: Int
    public var minute: Int

    public init(preset: Preset, hour: Int = 6, minute: Int = 30) {
        self.preset = preset
        self.hour = hour
        self.minute = minute
    }

    /// Nil where the server has none, or one this app does not know.
    init?(_ schedule: JSONValue?) {
        guard let schedule, let preset = schedule.text("preset").flatMap(Preset.init) else {
            return nil
        }
        self.init(
            preset: preset, hour: schedule.number("hour") ?? 6,
            minute: schedule.number("minute") ?? 30)
    }

    /// The time goes along only where it counts.
    var body: JSONValue {
        guard preset == .daily else { return ["preset": .string(preset.rawValue)] }
        return [
            "preset": .string(preset.rawValue), "hour": .number(Decimal(hour)),
            "minute": .number(Decimal(minute)),
        ]
    }

    /// `every day at 6:30 AM`.
    public func words(_ values: Values) -> String {
        switch preset {
        case .hourly: "every hour"
        case .everySixHours: "every 6 hours"
        case .everyTwelveHours: "every 12 hours"
        case .daily: "every day at \(Self.clock(hour, minute, values))"
        }
    }

    /// `6:30 AM`, or `06:30` where the Mac's clock has 24 hours.
    static func clock(_ hour: Int, _ minute: Int, _ values: Values) -> String {
        let moment = Self.moment(hour, minute, in: .gmt)
        var format = Date.FormatStyle(date: .omitted, time: .shortened, locale: values.locale)
        format.timeZone = .gmt
        return moment.formatted(format)
    }

    /// A moment that shows this time in `zone`, for a time field. Its day has no clock change.
    public static func moment(_ hour: Int, _ minute: Int, in zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = DateComponents(year: 2026, month: 1, day: 15, hour: hour, minute: minute)
        return calendar.date(from: parts) ?? .distantPast
    }

    /// The same schedule at the time a time field shows.
    public func at(_ moment: Date, in zone: TimeZone) -> SyncTimes {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.hour, .minute], from: moment)
        return SyncTimes(preset: preset, hour: parts.hour ?? hour, minute: parts.minute ?? minute)
    }

    public static let help =
        "How often Purser pulls new data from SimpleFIN; the Bridge allows at most 24 fetches per "
        + "day."
    public static let staleHelp =
        "An account whose bank balance has not updated for longer is flagged here and to your "
        + "agent."
    public static let clockChanges =
        "The time stays the same on the clock when daylight saving starts or ends. A time the "
        + "clocks skip that night runs an hour later; a time in the repeated hour runs twice."
    public static let laterHelp =
        "This instance runs its scheduler in a separate worker: changes apply when the worker "
        + "restarts."

    /// The days a bank's balance may stay the same, as the server takes them.
    public static let staleDays = 1...90
    public static let staleProblem = "Stale after must be a whole number of days from 1 to 90."
}
