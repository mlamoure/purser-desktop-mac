import Foundation

/// Something the Settings window holds, by the name the web gives it, and where the window has it.
public struct SettingsSection: Hashable, Sendable, Identifiable {
    public enum Group: String, CaseIterable, Sendable, Identifiable {
        case finances = "Your finances"
        case agents = "Agents"
        case you = "You"
        case administration = "Administration"

        public var id: Self { self }

        /// What the group's heading adds.
        public var note: String? {
            self == .administration ? "Only administrators see these." : nil
        }
    }

    public enum ID: String, Sendable {
        case connections, categories, rules, marketData, agents, devices, account, general, users
        case security, audit
        case categorization, events, askBefore, integration, reach
    }

    public let id: ID
    public let name: String
    /// What it is for.
    public let about: String
    public let group: Group
    /// The pane of the Settings window, and the place in it.
    public let pane: String
    public let row: String?
    let isForAdministrators: Bool
    /// A part of a section, which only the search shows.
    let isPart: Bool

    private init(
        _ id: ID, _ name: String, _ about: String, _ group: Group, pane: String,
        row: String? = nil, forAdministrators: Bool = false, isPart: Bool = false
    ) {
        self.id = id
        self.name = name
        self.about = about
        self.group = group
        self.pane = pane
        self.row = row
        isForAdministrators = forAdministrators
        self.isPart = isPart
    }

    /// The web's sections in its order and words. Signed-in devices, a part of Agents & API there,
    /// is a pane of its own here.
    static let all = [
        SettingsSection(
            .connections, "Connections",
            "Your banks by provider, how often Purser checks them, and older history.", .finances,
            pane: "connections"),
        SettingsSection(
            .categories, "Categories", "Your category list and optional AI categorization.",
            .finances, pane: "categories"),
        SettingsSection(
            .categorization, "AI categorization", "In Categories.", .finances, pane: "categories",
            forAdministrators: true, isPart: true),
        SettingsSection(
            .rules, "Rules",
            "What Purser does on its own: link transfers, file and rename transactions.",
            .finances, pane: "rules"),
        SettingsSection(
            .marketData, "Market data",
            "Where share prices come from, and how old a price may be before it counts as stale.",
            .finances, pane: "market-data"),
        SettingsSection(
            .agents, "Agents & API", "Agent tools, API tokens and events.", .agents,
            pane: "agents", row: "tokens"),
        SettingsSection(
            .events, "Events", "In Agents & API.", .agents, pane: "agents", row: "events",
            forAdministrators: true, isPart: true),
        SettingsSection(
            .askBefore, "Ask me before", "In Agents & API.", .agents, pane: "agents",
            row: "ask-before", forAdministrators: true, isPart: true),
        SettingsSection(
            .integration, "Agent Purser UI integration", "In Agents & API.", .agents,
            pane: "agents", row: "integration", isPart: true),
        SettingsSection(
            .devices, "Signed-in devices",
            "Every browser and app that is signed in, and connecting another one.", .agents,
            pane: "devices"),
        SettingsSection(
            .account, "Your account", "Your own sign-in to Purser: change your password.", .you,
            pane: "general", row: "account"),
        SettingsSection(
            .general, "General",
            "Time zone, automatic transfer linking, when a changed bill price alerts you, and "
                + "what Needs attention counts.", .administration, pane: "general",
            forAdministrators: true),
        SettingsSection(
            .reach, "How Purser is reached", "In General.", .administration, pane: "general",
            forAdministrators: true, isPart: true),
        SettingsSection(
            .users, "Users",
            "Who can sign in, and whether they are an administrator or a member.",
            .administration, pane: "users", forAdministrators: true),
        SettingsSection(
            .security, "Security",
            "Single sign-on, how long a sign-in lasts, and the encryption key.", .administration,
            pane: "security", row: "security", forAdministrators: true),
        SettingsSection(
            .audit, "Audit log", "Every change, the person or agent who made it, and when.",
            .administration, pane: "security", row: "audit", forAdministrators: true),
    ]

    /// What the pane shows: every section, or while something is typed what has all of its words.
    public static func list(
        matching text: String = "", forAdministrator isAdministrator: Bool
    ) -> [SettingsSection] {
        let words = text.split(whereSeparator: \.isWhitespace)
        return all.filter { place in
            if place.isForAdministrators && !isAdministrator { return false }
            if words.isEmpty { return !place.isPart }
            // The part says where it is, which is no reason to find it.
            let said = place.isPart ? place.name : "\(place.name) \(place.about)"
            return words.allSatisfy { said.localizedStandardContains($0) }
        }
    }

    /// What Return in the search field opens: the first whose name has the words, else the first.
    public static func best(_ places: [SettingsSection], for text: String) -> SettingsSection? {
        let words = text.split(whereSeparator: \.isWhitespace)
        if words.isEmpty { return nil }
        return places.first { place in
            words.allSatisfy { place.name.localizedStandardContains($0) }
        } ?? places.first
    }
}
