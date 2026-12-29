import Foundation

/// How the agent shows in Purser (`GET /config/agent-ui`), as the pane edits it.
public struct AgentIntegration: Hashable, Sendable, Decodable {
    public let isEnabled: Bool
    /// Empty for the web's word, "Agent".
    public let name: String
    /// A Material Symbols name. Nil for the Purser robot.
    public let icon: String?
    public let expireDays: Int

    private enum CodingKeys: String, CodingKey {
        case isEnabled = "agent_ui_enabled"
        case name = "agent_ui_name"
        case icon = "agent_ui_icon"
        case expireDays = "agent_ui_expire_days"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try values.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
        icon = try values.decodeIfPresent(String.self, forKey: .icon)
        expireDays = try values.decodeIfPresent(Int.self, forKey: .expireDays) ?? 7
    }

    /// One change, or why it is not sent.
    public enum Change: Hashable, Sendable {
        case enabled(Bool)
        case name(String)
        case icon(String?)
        case expireDays(String)
    }

    static let nameLimit = 40
    static let expireRange = 1...90
    public static let suggestions = [
        "smart_toy", "terminal", "memory", "psychology", "rocket_launch",
    ]

    /// What to send. Nil when it is what the server has already.
    func body(_ change: Change) throws -> JSONValue? {
        switch change {
        case .enabled(let isOn):
            return isOn == isEnabled ? nil : ["agent_ui_enabled": .bool(isOn)]
        case .name(let text):
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.unicodeScalars.count <= Self.nameLimit else {
                throw SettingsProblem("Use up to \(Self.nameLimit) characters for the name.")
            }
            return text == name ? nil : ["agent_ui_name": .string(text)]
        case .icon(let new):
            if let new, new.range(of: "^[a-z0-9_]{1,64}$", options: .regularExpression) == nil {
                throw SettingsProblem(
                    "Use lowercase letters, numbers, and underscores for the icon name.")
            }
            return new == icon ? nil : ["agent_ui_icon": new.map(JSONValue.string) ?? .null]
        case .expireDays(let text):
            guard let days = DaysSetting.whole(text, in: Self.expireRange) else {
                throw SettingsProblem("Enter a whole number from 1 to 90 days.")
            }
            return days == expireDays ? nil : ["agent_ui_expire_days": .number(Decimal(days))]
        }
    }

    // MARK: Words

    public static let enabledHelp =
        "Off hides the agent group from every page. Your agent’s token keeps its access."
    public static let nameHelp = "Shown on every agent button. Left empty, it is “Agent”."
    public static let iconHelp =
        "Any icon name from Google’s Material Symbols. Purser downloads that one icon when you "
        + "choose it and keeps it, so pages never call out for it."
    public static let expiryHelp =
        "Applies to questions and requests your agent has not picked up."
    public static let hidden = "Agent tools are hidden."
}
