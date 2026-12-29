import Foundation

/// The server's limits on a question.
public enum AgentLimits {
    public static let items = 20
    public static let text = 4_000
    static let threads = 30
    static let pins = 100
}

/// Ask, or have the agent change something.
public enum AgentMode: String, Hashable, Sendable, CaseIterable, Decodable {
    case question, change

    public init(from decoder: any Decoder) throws {
        self = Self(rawValue: try String(from: decoder)) ?? .question
    }
}

/// Where a request is. The app shows one it does not know as plain words and offers nothing on it.
public enum AgentRequestStatus: Hashable, Sendable, Decodable {
    case queued, claimed, answered, expired, cleared
    case other(String)

    public init(from decoder: any Decoder) throws { self.init(try String(from: decoder)) }

    init(_ code: String) {
        self =
            switch code {
            case "queued": .queued
            case "claimed": .claimed
            case "answered": .answered
            case "expired": .expired
            case "cleared": .cleared
            default: .other(code)
            }
    }

    public var code: String {
        switch self {
        case .queued: "queued"
        case .claimed: "claimed"
        case .answered: "answered"
        case .expired: "expired"
        case .cleared: "cleared"
        case .other(let code): code
        }
    }

    /// Waiting for the agent, or with it.
    public var isOpen: Bool { self == .queued || self == .claimed }
    /// It takes no follow-up. It can be sent again.
    public var isClosed: Bool { self == .expired || self == .cleared }
}

/// A row an answer names: `transaction`, `account`, `budget`, `schedule`, `category`, `rule`,
/// `holding` or `lot`.
public struct AgentReference: Hashable, Sendable, Decodable {
    public let kind: String
    public let id: String
    public let label: String

    public init(kind: String, id: String, label: String) {
        self.kind = kind
        self.id = id
        self.label = label
    }
}

/// One message, line of activity or answer.
public struct AgentEntry: Hashable, Sendable, Decodable, Identifiable {
    public enum Kind: Hashable, Sendable {
        /// What the person wrote: the question, or a follow-up.
        case person
        case answer
        /// What the agent or Purser says it is doing.
        case activity
    }

    public let id: String
    public let seq: Int
    public let at: Date
    public let kind: Kind
    public let authorName: String?
    /// Nil when it was deleted. An answer is the agent's own text: never trusted as markup.
    public let text: String?
    public let references: [AgentReference]
    public let suggestedChange: String?
    public let mode: AgentMode?
    /// The agent said that it could not do it.
    public let couldNot: Bool

    private enum CodingKeys: String, CodingKey {
        case id, seq, at, kind, text, mode, outcome
        case authorName = "author_name"
        case references = "refs"
        case suggestedChange = "suggested_change"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        seq = try values.decode(Int.self, forKey: .seq)
        at = try values.decode(Date.self, forKey: .at)
        kind =
            switch try values.decode(String.self, forKey: .kind) {
            case "question", "reply": .person
            case "answer": .answer
            default: .activity
            }
        authorName = try values.decodeIfPresent(String.self, forKey: .authorName)
        text = try values.decodeIfPresent(String.self, forKey: .text)
        references = try values.decode([AgentReference].self, forKey: .references)
        suggestedChange = try values.decodeIfPresent(String.self, forKey: .suggestedChange)
        mode = try values.decodeIfPresent(AgentMode.self, forKey: .mode)
        couldNot = try values.decodeIfPresent(String.self, forKey: .outcome) == "could_not"
    }
}

/// A request and everything said about it.
public struct AgentThread: Hashable, Sendable, Decodable, Identifiable {
    public let id: String
    public let mode: AgentMode
    public let status: AgentRequestStatus
    /// Kept as they came: a suggested change asks about the same items again.
    public let items: [AgentAnchor]
    public let claimedAt: Date?
    public let seenAt: Date?
    public let entries: [AgentEntry]

    private enum CodingKeys: String, CodingKey {
        case id, mode, status, entries
        case items = "anchors"
        case claimedAt = "claimed_at"
        case seenAt = "seen_at"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        mode = try values.decode(AgentMode.self, forKey: .mode)
        status = try values.decode(AgentRequestStatus.self, forKey: .status)
        items = try values.decode([JSONValue].self, forKey: .items).map(AgentAnchor.init(server:))
        claimedAt = try values.decodeIfPresent(Date.self, forKey: .claimedAt)
        seenAt = try values.decodeIfPresent(Date.self, forKey: .seenAt)
        entries = try values.decode([AgentEntry].self, forKey: .entries)
    }

    public var latestAnswer: AgentEntry? { entries.last { $0.kind == .answer } }
    public var latestMessage: AgentEntry? { entries.last { $0.kind == .person } }

    /// What a follow-up starts as: whatever the person asked last.
    public var followUpMode: AgentMode { latestMessage?.mode ?? mode }

    /// The answer nobody has opened yet.
    public var unseenAnswer: AgentEntry? {
        status == .answered && seenAt == nil ? latestAnswer : nil
    }

    /// When the agent took it, as long as it has said nothing since.
    public var pickedUpAt: Date? {
        guard status == .claimed, let claimedAt,
            !entries.contains(where: { $0.kind == .activity && $0.at >= claimedAt })
        else { return nil }
        return claimedAt
    }
}

/// A request in the list.
public struct AgentThreadItem: Hashable, Sendable, Decodable, Identifiable {
    struct Holding: Hashable, Sendable, Decodable {
        let symbol: String
        let accountID: String?

        private enum CodingKeys: String, CodingKey {
            case symbol
            case accountID = "account_id"
        }
    }

    public let id: String
    public let mode: AgentMode
    public let status: AgentRequestStatus
    public let preview: String?
    public let createdAt: Date
    public let queuedAt: Date
    public let answeredAt: Date?
    public let seenAt: Date?
    let transactions: [String]
    let holdings: [Holding]

    private enum CodingKeys: String, CodingKey {
        case id, mode, status, holdings
        case preview = "text_preview"
        case createdAt = "created_at"
        case queuedAt = "queued_at"
        case answeredAt = "answered_at"
        case seenAt = "seen_at"
        case transactions = "transaction_ids"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        mode = try values.decode(AgentMode.self, forKey: .mode)
        status = try values.decode(AgentRequestStatus.self, forKey: .status)
        preview = try values.decodeIfPresent(String.self, forKey: .preview)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        queuedAt = try values.decode(Date.self, forKey: .queuedAt)
        answeredAt = try values.decodeIfPresent(Date.self, forKey: .answeredAt)
        seenAt = try values.decodeIfPresent(Date.self, forKey: .seenAt)
        transactions = try values.decodeIfPresent([String].self, forKey: .transactions) ?? []
        holdings = try values.decodeIfPresent([Holding].self, forKey: .holdings) ?? []
    }

    public var hasNewAnswer: Bool { status == .answered && seenAt == nil }
    /// When it last moved: its answer, else when it went to the queue.
    public var movedAt: Date { status == .answered ? answeredAt ?? queuedAt : queuedAt }

    static let pinLife: TimeInterval = 7 * 86_400

    /// When its rows lose their sign. An open request keeps it.
    var pinLapses: Date? {
        status == .answered ? answeredAt?.addingTimeInterval(Self.pinLife) : nil
    }
}

/// How the agent is, and what waits for it.
public struct AgentSummary: Hashable, Sendable, Decodable {
    public enum Presence: Hashable, Sendable {
        case never, connected, disconnected
    }

    public struct Agent: Hashable, Sendable, Decodable {
        public let presence: Presence
        public let name: String
        public let lastHeardAt: Date?
        public let tokenName: String?
        /// The Material Symbols name of the icon chosen for it. Nil for the server's own.
        public let icon: String?

        private enum CodingKeys: String, CodingKey {
            case state, name
            case iconURL = "icon_url"
            case lastHeardAt = "last_heard_at"
            case tokenName = "token_name"
        }

        public init(
            presence: Presence, name: String, lastHeardAt: Date?, tokenName: String?,
            icon: String? = nil
        ) {
            self.presence = presence
            self.name = AgentWords.name(name)
            self.lastHeardAt = lastHeardAt
            self.tokenName = tokenName
            self.icon = icon
        }

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            let presence: Presence =
                switch try values.decode(String.self, forKey: .state) {
                case "never": .never
                case "connected": .connected
                default: .disconnected
                }
            self.init(
                presence: presence,
                name: try values.decode(String.self, forKey: .name),
                lastHeardAt: try values.decodeIfPresent(Date.self, forKey: .lastHeardAt),
                tokenName: try values.decodeIfPresent(String.self, forKey: .tokenName),
                icon: try values.decodeIfPresent(String.self, forKey: .iconURL).flatMap(
                    Self.icon(at:)))
        }

        /// The address of the icon's picture has its name: `/agent-ui/icon.svg?v=terminal`.
        private static func icon(at address: String) -> String? {
            URLComponents(string: address)?.queryItems?.first { $0.name == "v" }?.value
        }
    }

    public let queued: Int
    public let working: Int
    public let unseen: Int
    public let agent: Agent

    private enum CodingKeys: String, CodingKey {
        case queued, agent
        case working = "claimed"
        case unseen = "answered_unseen"
    }

    public init(queued: Int, working: Int, unseen: Int, agent: Agent) {
        self.queued = queued
        self.working = working
        self.unseen = unseen
        self.agent = agent
    }
}

/// The household's settings for the agent tools.
public struct AgentSettings: Hashable, Sendable, Decodable {
    public let isEnabled: Bool
    public let expireDays: Int
    public let publicURL: String

    private enum CodingKeys: String, CodingKey {
        case isEnabled = "agent_ui_enabled"
        case expireDays = "agent_ui_expire_days"
        case publicURL = "public_url"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try values.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        expireDays = try values.decodeIfPresent(Int.self, forKey: .expireDays) ?? 7
        publicURL = try values.decode(String.self, forKey: .publicURL)
    }
}
