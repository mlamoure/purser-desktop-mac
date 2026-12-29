import Foundation

/// What an administrator can change on the server, as far as these panes show it (`GET /config`).
public struct ServerSettings: Hashable, Sendable, Decodable {
    public let timeZone: String
    public let autoMatch: String
    public let transferWindowDays: Int
    public let entryMatchDays: Int
    public let attentionDays: Int
    /// Nil on a server from before it could be set.
    public let scheduleDays: Int?
    public let grafanaURL: String?
    public let askBefore: String
    public let callbackOrigins: [String]

    private enum Keys: String, CodingKey {
        case values
        case timeZone = "timezone"
        case autoMatch = "auto_match"
        case transferWindowDays = "transfer_window_days"
        case entryMatchDays = "entry_match_days"
        case attentionDays = "attention_uncategorized_days"
        case scheduleDays = "schedule_materialize_days"
        case grafanaURL = "grafana_url"
        case askBefore = "ask_before"
        case callbackOrigins = "event_callback_origins"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
            .nestedContainer(keyedBy: Keys.self, forKey: .values)
        timeZone = try values.decode(String.self, forKey: .timeZone)
        autoMatch = try values.decode(String.self, forKey: .autoMatch)
        transferWindowDays = try values.decode(Int.self, forKey: .transferWindowDays)
        entryMatchDays = try values.decode(Int.self, forKey: .entryMatchDays)
        attentionDays = try values.decode(Int.self, forKey: .attentionDays)
        scheduleDays = try values.decodeIfPresent(Int.self, forKey: .scheduleDays)
        grafanaURL = try values.decodeIfPresent(String.self, forKey: .grafanaURL)
        askBefore = try values.decode(String.self, forKey: .askBefore)
        callbackOrigins =
            try values.decodeIfPresent([String].self, forKey: .callbackOrigins) ?? []
    }
}

/// One setting, with the value to give it.
public enum SettingChange: Hashable, Sendable {
    case timeZone(String)
    case autoMatch(String)
    case transferWindow(days: Int)
    case entryMatch(days: Int)
    case attention(days: Int)
    case schedules(days: Int)
    /// Nil leaves the links out.
    case grafanaURL(String?)
    case askBefore(String)
    case callbackOrigins([String])

    var body: JSONValue {
        switch self {
        case .timeZone(let zone): ["timezone": .string(zone)]
        case .autoMatch(let mode): ["auto_match": .string(mode)]
        case .transferWindow(let days): ["transfer_window_days": .number(Decimal(days))]
        case .entryMatch(let days): ["entry_match_days": .number(Decimal(days))]
        case .attention(let days): ["attention_uncategorized_days": .number(Decimal(days))]
        case .schedules(let days): ["schedule_materialize_days": .number(Decimal(days))]
        case .grafanaURL(let url): ["grafana_url": url.map(JSONValue.string) ?? .null]
        case .askBefore(let choice): ["ask_before": .string(choice)]
        case .callbackOrigins(let origins):
            ["event_callback_origins": .array(origins.map(JSONValue.string))]
        }
    }
}

/// A setting that is a number of days, with the range the server takes.
public enum DaysSetting: CaseIterable, Sendable {
    case entryMatch, attention, schedules

    public var range: ClosedRange<Int> {
        switch self {
        case .entryMatch: 0...14
        case .attention: 1...3650
        case .schedules: 30...365
        }
    }

    public func change(_ days: Int) -> SettingChange {
        switch self {
        case .entryMatch: .entryMatch(days: days)
        case .attention: .attention(days: days)
        case .schedules: .schedules(days: days)
        }
    }

    public func value(in settings: ServerSettings) -> Int? {
        switch self {
        case .entryMatch: settings.entryMatchDays
        case .attention: settings.attentionDays
        case .schedules: settings.scheduleDays
        }
    }

    /// The change a person typed. Throws why it is not sent.
    public func change(typed text: String) throws -> SettingChange {
        guard let days = days(text) else { throw SettingsProblem(problem) }
        return change(days)
    }

    /// A whole number in the range. Nil for anything else.
    public func days(_ text: String) -> Int? { Self.whole(text, in: range) }

    public var problem: String {
        "Enter a whole number of days from \(range.lowerBound) to \(range.upperBound)."
    }

    static func whole(_ text: String, in range: ClosedRange<Int>) -> Int? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(text).flatMap { range.contains($0) ? $0 : nil }
    }
}
