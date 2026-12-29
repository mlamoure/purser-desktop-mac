import Foundation

/// One entry of the audit log (`GET /audit/activity`).
public struct AuditEntry: Identifiable, Hashable, Sendable, Decodable {
    /// Who acted, as recorded at the time.
    struct Actor: Hashable, Sendable, Decodable {
        let name: String
        let kind: String
        let tokenID: String?
        let integrationID: String?
        let userName: String?
        let scopes: [String]
        /// Who allowed it, and when.
        let authorization: JSONValue?
        /// False on an entry from before Purser recorded who acted: the name is today's.
        let isRecorded: Bool

        enum CodingKeys: String, CodingKey {
            case name, kind, scopes, authorization
            case tokenID = "token_id"
            case integrationID = "integration_id"
            case userName = "user_name"
            case isRecorded = "historical"
        }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            name = try values.decodeIfPresent(String.self, forKey: .name) ?? "System"
            kind = try values.decodeIfPresent(String.self, forKey: .kind) ?? "system"
            tokenID = try values.decodeIfPresent(String.self, forKey: .tokenID)
            integrationID = try values.decodeIfPresent(String.self, forKey: .integrationID)
            userName = try values.decodeIfPresent(String.self, forKey: .userName)
            scopes = try values.decodeIfPresent([String].self, forKey: .scopes) ?? []
            authorization = try values.decodeIfPresent(JSONValue.self, forKey: .authorization)
            isRecorded = try values.decodeIfPresent(Bool.self, forKey: .isRecorded) ?? true
        }
    }

    /// What the answer to a call held.
    struct Sharing: Hashable, Sendable, Decodable {
        let fields: [String]
        let dataTypes: [String]
        let withheld: [String]
        let count: Int?
        let unit: String
        /// Ledger paths.
        let accounts: [String]
        let requestedAccounts: [String]
        let requestedCoverage: [String: String]
        /// `from` and `to`.
        let dates: [String: String]?
        let hasMore: Bool
        let isPartial: Bool

        enum CodingKeys: String, CodingKey {
            case fields, withheld, accounts
            case dataTypes = "data_types"
            case count = "record_count"
            case unit = "count_unit"
            case requestedAccounts = "requested_accounts"
            case requestedCoverage = "requested_coverage"
            case dates = "returned_dates"
            case hasMore = "response_has_more"
            case isPartial = "partial"
        }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            func list(_ key: CodingKeys) throws -> [String] {
                try values.decodeIfPresent([String].self, forKey: key) ?? []
            }
            fields = try list(.fields)
            dataTypes = try list(.dataTypes)
            withheld = try list(.withheld)
            count = try values.decodeIfPresent(Int.self, forKey: .count)
            unit = try values.decodeIfPresent(String.self, forKey: .unit) ?? "records"
            accounts = try list(.accounts)
            requestedAccounts = try list(.requestedAccounts)
            requestedCoverage =
                try values.decodeIfPresent([String: String].self, forKey: .requestedCoverage) ?? [:]
            dates = try values.decodeIfPresent([String: String].self, forKey: .dates)
            hasMore = try values.decodeIfPresent(Bool.self, forKey: .hasMore) ?? false
            isPartial = try values.decodeIfPresent(Bool.self, forKey: .isPartial) ?? false
        }
    }

    /// What a call asked to leave out, what its answer left out, and what it returned that names
    /// merchants or holds texts or amounts.
    struct Privacy: Hashable, Sendable, Decodable {
        let requested: [String]
        let withheld: [String]
        let identifiable: [String]
    }

    public let id: String
    public let at: Date
    /// `read`, `write` or `change`.
    let kind: String
    let action: String
    let subject: String
    /// What else belongs to the same request has it too.
    public let request: String?
    let channel: String?
    let outcome: String
    let actor: Actor
    let sharing: Sharing?
    let privacy: Privacy?
    let extraFields: [String]
    let requestedExtra: [String]
    let changes: JSONValue?
    let technical: JSONValue?
    let completion: String?

    private enum CodingKeys: String, CodingKey {
        case id, at, kind, action, channel, outcome, sharing, privacy, technical
        case subject = "entity_type"
        case request = "request_id"
        case actor = "identity"
        case extraFields = "extra_fields"
        case requestedExtra = "requested_extra"
        case changes = "before_after"
        case completion = "completion_point"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        at = try values.decode(Date.self, forKey: .at)
        kind = try values.decode(String.self, forKey: .kind)
        action = try values.decode(String.self, forKey: .action)
        subject = try values.decode(String.self, forKey: .subject)
        request = try values.decodeIfPresent(String.self, forKey: .request)
        channel = try values.decodeIfPresent(String.self, forKey: .channel)
        outcome = try values.decode(String.self, forKey: .outcome)
        actor = try values.decode(Actor.self, forKey: .actor)
        sharing = try values.decodeIfPresent(Sharing.self, forKey: .sharing)
        privacy = try values.decodeIfPresent(Privacy.self, forKey: .privacy)
        extraFields = try values.decodeIfPresent([String].self, forKey: .extraFields) ?? []
        requestedExtra = try values.decodeIfPresent([String].self, forKey: .requestedExtra) ?? []
        changes = try values.decodeIfPresent(JSONValue.self, forKey: .changes)
        technical = try values.decodeIfPresent(JSONValue.self, forKey: .technical)
        completion = try values.decodeIfPresent(String.self, forKey: .completion)
    }

    /// Whether an integration made the call, whose access the Agents & API pane manages.
    public var isIntegration: Bool { actor.kind == "api" }
}

/// A page of the log, newest first.
struct AuditPage: Sendable, Decodable {
    let items: [AuditEntry]
    let next: String?

    enum CodingKeys: String, CodingKey {
        case items
        case next = "next_cursor"
    }
}

/// What the log can be filtered by, and how much of it is kept (`GET /audit/options`).
public struct AuditOptions: Hashable, Sendable, Decodable {
    public struct Option: Hashable, Sendable, Decodable, Identifiable {
        public let id: String
        public let name: String
    }

    public let integrations: [Option]
    public let accounts: [Option]
    public let dataTypes: [String]
    let retentionDays: Int
    let earliest: Date?
    private let health: JSONValue?

    private enum CodingKeys: String, CodingKey {
        case integrations, accounts
        case dataTypes = "data_types"
        case retentionDays = "retention_days"
        case earliest = "retained_since"
        case health = "capture_health"
    }

    public func retention(_ values: Values) -> String {
        "Retention: \(values.count(retentionDays, "day", "days")). Earliest retained entry: "
            + (earliest.map { values.time($0) } ?? "none") + "."
    }

    /// What to know when Purser could not record something. Nil when it always could.
    public func captureProblem(_ values: Values) -> String? {
        guard case .number(let failures)? = health?["failures"], failures > 0 else { return nil }
        let since = health?["since"].flatMap(AuditWords.moment).map { " since \(values.time($0))" }
        return "Audit capture or completion failed "
            + values.count(NSDecimalNumber(decimal: failures).intValue, "time", "times")
            + " in this server process\(since ?? ""). Integration data is withheld when the "
            + "initial record cannot be saved. Missing completion evidence is shown as delivery "
            + "uncertain."
    }
}
