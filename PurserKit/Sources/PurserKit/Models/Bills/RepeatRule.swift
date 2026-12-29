import Foundation

/// When a schedule happens, as an RFC 5545 rule. A schedule an agent wrote may also have lines of
/// extra or left-out dates (`EXDATE`, `RDATE`); they are kept. A port of the web's `cadence.ts`.
public struct RepeatRule: Hashable, Sendable {
    public let text: String

    public init(_ text: String) { self.text = text }

    /// What the server stores for `once: true`. Any rule with one occurrence reads as once.
    public static let once = RepeatRule("FREQ=DAILY;COUNT=1")

    public var isEmpty: Bool { text.isEmpty }

    /// The rule itself and its other lines, split on white space as the server's parser does.
    private var parts: (rule: String, others: [String]) {
        var lines = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let others = ["EXDATE", "RDATE", "EXRULE", "DTSTART"]
        let place = lines.firstIndex { line in
            !others.contains { line.uppercased().hasPrefix("\($0);") }
                && !others.contains { line.uppercased().hasPrefix("\($0):") }
        }
        guard let place else { return ("", lines) }
        let rule = lines.remove(at: place)
        return (rule, lines)
    }

    /// The rule's parameters by their names in capitals.
    public var parameters: [String: String] {
        var rule = parts.rule
        if rule.uppercased().hasPrefix("RRULE:") { rule = String(rule.dropFirst(6)) }
        var found: [String: String] = [:]
        for part in rule.split(separator: ";") {
            let pair = part.split(separator: "=", omittingEmptySubsequences: false)
            guard pair.count > 1, !pair[0].isEmpty, !pair[1].isEmpty else { continue }
            found[pair[0].uppercased()] = String(pair[1])
        }
        return found
    }

    /// The parameters the form's picker writes: all but the end.
    var pickerParameters: [String: String] {
        parameters.filter { $0.key != "UNTIL" && $0.key != "COUNT" }
    }

    var hasExclusions: Bool { text.uppercased().contains("EXDATE") }

    /// The last day it can fall on, from its `UNTIL`.
    public var until: LedgerDay? {
        guard let value = parameters["UNTIL"], value.count >= 8 else { return nil }
        let digits = Array(value)
        return LedgerDay(
            "\(String(digits[0..<4]))-\(String(digits[4..<6]))-\(String(digits[6..<8]))")
    }

    /// The rule ending on `day`, as the server writes `ends_on`: a count gives way. Nil takes the
    /// last day away.
    public func ending(on day: LedgerDay?) -> RepeatRule {
        let (rule, others) = parts
        let dropped = day == nil ? ["UNTIL"] : ["UNTIL", "COUNT"]
        var kept = rule.split(separator: ";").map(String.init).filter { part in
            !dropped.contains(part.prefix { $0 != "=" }.uppercased())
        }
        if let day { kept.append("UNTIL=\(day.iso.replacing("-", with: ""))") }
        return RepeatRule(([kept.joined(separator: ";")] + others).joined(separator: "\n"))
    }

    /// This rule with what the picker does not edit taken from `previous`: its end and its extra
    /// dates.
    public func keepingExtras(of previous: RepeatRule) -> RepeatRule {
        let old = previous.parameters
        // A count of one is "Once" itself, not an end.
        let ends = ["UNTIL", "COUNT"].compactMap { name in
            old[name].flatMap { name == "COUNT" && $0 == "1" ? nil : "\(name)=\($0)" }
        }
        return RepeatRule(
            ([([text] + ends).joined(separator: ";")] + previous.parts.others)
                .joined(separator: "\n"))
    }
}

/// What "Repeats" offers.
public enum Cadence: String, CaseIterable, Sendable {
    case once, weekly, biweekly, semimonthly, monthly, quarterly, yearly, custom

    public var label: String {
        switch self {
        case .once: "Once"
        case .weekly: "Weekly"
        case .biweekly: "Every 2 weeks"
        case .semimonthly: "Twice a month"
        case .monthly: "Monthly"
        case .quarterly: "Every 3 months"
        case .yearly: "Yearly"
        case .custom: "Custom rule"
        }
    }

    public var hasWeekday: Bool { self == .weekly || self == .biweekly }
    public var hasDay: Bool {
        [.semimonthly, .monthly, .quarterly, .yearly].contains(self)
    }
}

/// The days of the week as a rule writes them.
public enum Weekday: String, CaseIterable, Sendable {
    case monday = "MO"
    case tuesday = "TU"
    case wednesday = "WE"
    case thursday = "TH"
    case friday = "FR"
    case saturday = "SA"
    case sunday = "SU"

    public var name: String {
        switch self {
        case .monday: "Monday"
        case .tuesday: "Tuesday"
        case .wednesday: "Wednesday"
        case .thursday: "Thursday"
        case .friday: "Friday"
        case .saturday: "Saturday"
        case .sunday: "Sunday"
        }
    }
}

/// The form's fields for a repeat rule.
public struct CadencePicker: Hashable, Sendable {
    public var cadence: Cadence
    public var weekday: Weekday
    /// 1 to 28, so that every month has it.
    public var day: Int
    public var secondDay: Int
    public var month: Int
    /// The rule as typed, for `custom`.
    public var custom: String

    /// Monthly on today's day.
    public init(today: LedgerDay) {
        cadence = .monthly
        weekday = .friday
        day = today.day
        secondDay = 20
        month = today.month
        custom = ""
    }

    /// The fields that write `schedule`'s rule. Where none do (every 4 weeks, a month's last day)
    /// it is a custom rule, as written.
    public init(_ schedule: Schedule, today: LedgerDay) {
        self.init(schedule.rule, today: today)
        if schedule.isOnce { cadence = .once }
    }

    init(_ rule: RepeatRule, today: LedgerDay) {
        self.init(today: today)
        custom = rule.text
        let own = rule.parameters
        let days = own["BYMONTHDAY"]?.split(separator: ",").compactMap { Int($0) } ?? []
        let interval = own["INTERVAL"] ?? "1"
        cadence =
            switch (own["FREQ"], interval) {
            case ("WEEKLY", "2"): .biweekly
            case ("WEEKLY", _): .weekly
            case ("MONTHLY", "3"): .quarterly
            case ("MONTHLY", _) where days.count == 2: .semimonthly
            case ("MONTHLY", "1"): .monthly
            case ("YEARLY", _): .yearly
            default: .custom
            }
        weekday = own["BYDAY"].flatMap(Weekday.init) ?? weekday
        day = days.first ?? day
        secondDay = days.count > 1 ? days[1] : secondDay
        month = own["BYMONTH"].flatMap { Int($0) } ?? month
        if self.rule.parameters != rule.pickerParameters { cadence = .custom }
    }

    public var rule: RepeatRule {
        let day = min(max(day, 1), 28)
        let second = min(max(secondDay, 1), 28)
        let text =
            switch cadence {
            case .once: RepeatRule.once.text
            case .weekly: "FREQ=WEEKLY;BYDAY=\(weekday.rawValue)"
            case .biweekly: "FREQ=WEEKLY;INTERVAL=2;BYDAY=\(weekday.rawValue)"
            case .semimonthly:
                "FREQ=MONTHLY;BYMONTHDAY=\(min(day, second)),\(max(day, second))"
            case .monthly: "FREQ=MONTHLY;BYMONTHDAY=\(day)"
            case .quarterly: "FREQ=MONTHLY;INTERVAL=3;BYMONTHDAY=\(day)"
            case .yearly: "FREQ=YEARLY;BYMONTH=\(month);BYMONTHDAY=\(day)"
            case .custom: custom.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        return RepeatRule(text)
    }
}

extension Values {
    /// A rule in words: "monthly on the 15, until Dec 31, 2026", "once on Jan 2, 2027". Never the
    /// rule itself.
    public func cadence(_ rule: RepeatRule, start: LedgerDay?) -> String {
        let own = rule.parameters
        if own["COUNT"] == "1" { return start.map { "once on \(day($0))" } ?? "once" }
        let words = Self.repeats(rule, own)
        return rule.until.map { "\(words), until \(day($0))" } ?? words
    }

    private static func repeats(_ rule: RepeatRule, _ own: [String: String]) -> String {
        let interval = own["INTERVAL"] ?? "1"
        let days =
            own["BYMONTHDAY"].map { days in
                let each = days.split(separator: ",").map { $0 == "-1" ? "last day" : String($0) }
                return " on the \(each.joined(separator: " & "))"
            } ?? ""
        switch own["FREQ"] {
        case "WEEKLY":
            let weekday = own["BYDAY"].map { " on \(Weekday(rawValue: $0)?.name ?? $0)" } ?? ""
            return (interval == "1" ? "weekly" : "every \(interval) weeks") + weekday
        case "MONTHLY":
            guard interval == "1" else { return "every \(interval) months\(days)" }
            let isTwice = own["BYMONTHDAY"]?.contains(",") ?? false
            return (isTwice ? "semi-monthly" : "monthly") + days
        case "YEARLY":
            let month =
                own["BYMONTH"].map { number in
                    let name = Int(number).flatMap {
                        months.indices.contains($0 - 1) ? months[$0 - 1] : nil
                    }
                    return " in \(name ?? "month \(number)")"
                } ?? ""
            return "yearly\(month)\(days)\(rule.hasExclusions ? " (with exclusions)" : "")"
        case "DAILY":
            return interval == "1" ? "daily" : "every \(interval) days"
        default:
            return "custom schedule"
        }
    }

    private static let months = [
        "January", "February", "March", "April", "May", "June", "July", "August", "September",
        "October", "November", "December",
    ]
}
