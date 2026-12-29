import Foundation

/// Events sent to an address the administrator chose. What it is given to sign or to sign in with
/// is stored on the server and never comes back; this only says that there is something.
public struct Webhook: Hashable, Sendable, Identifiable, Decodable {
    public enum Kind: String, Hashable, Sendable {
        case generic
        case openClaw = "openclaw"
    }

    struct Filters: Hashable, Sendable, Decodable {
        let account: String?
        let category: String?
        let minAmount: String?
        let maxAmount: String?
        let direction: String?
        let text: [String]?

        private enum CodingKeys: String, CodingKey {
            case account, category, direction, text
            case minAmount = "min_amount"
            case maxAmount = "max_amount"
        }
    }

    struct OpenClaw: Hashable, Sendable, Decodable {
        let agent: String?
        let channel: String?
        let to: String?
        let instruction: String?

        private enum CodingKeys: String, CodingKey {
            case channel, to, instruction
            case agent = "agent_id"
        }
    }

    public let id: String
    public let kind: Kind
    public let url: String
    let eventTypes: [String]
    public let isOn: Bool
    public let hasSecret: Bool
    public let hasHeader: Bool
    let headerName: String?
    let filters: Filters?
    let includesCorrections: Bool
    let openClaw: OpenClaw?
    /// Stored values the server cannot decrypt: `filters`, `openclaw`.
    let unreadable: [String]
    let failingSince: Date?
    let givenUp: Int

    private enum CodingKeys: String, CodingKey {
        case id, kind, url, filters, unreadable
        case eventTypes = "event_types"
        case isOn = "active"
        case hasSecret = "has_secret"
        case hasHeader = "has_auth_header"
        case headerName = "auth_header_name"
        case includesCorrections = "include_corrections"
        case openClaw = "openclaw"
        case failingSince = "failing_since"
        case givenUp = "given_up"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        let code = try values.decodeIfPresent(String.self, forKey: .kind)
        kind = code.flatMap(Kind.init) ?? .generic
        url = try values.decode(String.self, forKey: .url)
        eventTypes = try values.decode([String].self, forKey: .eventTypes)
        isOn = try values.decode(Bool.self, forKey: .isOn)
        hasSecret = try values.decode(Bool.self, forKey: .hasSecret)
        hasHeader = try values.decodeIfPresent(Bool.self, forKey: .hasHeader) ?? false
        headerName = try values.decodeIfPresent(String.self, forKey: .headerName)
        filters = try values.decodeIfPresent(Filters.self, forKey: .filters)
        includesCorrections =
            try values.decodeIfPresent(Bool.self, forKey: .includesCorrections) ?? false
        openClaw = try values.decodeIfPresent(OpenClaw.self, forKey: .openClaw)
        unreadable = try values.decodeIfPresent([String].self, forKey: .unreadable) ?? []
        failingSince = try values.decodeIfPresent(Date.self, forKey: .failingSince)
        givenUp = try values.decodeIfPresent(Int.self, forKey: .givenUp) ?? 0
    }

    public var events: String {
        eventTypes.contains("*") ? "all events" : eventTypes.joined(separator: ", ")
    }

    /// `Only: money in · text: refund`. Nil without filters.
    public var only: String? {
        guard let filters else { return nil }
        var parts: [String] = []
        if let account = filters.account { parts.append("account \(account)") }
        if let category = filters.category { parts.append("category \(category)") }
        if let least = filters.minAmount { parts.append("at least \(least)") }
        if let most = filters.maxAmount { parts.append("at most \(most)") }
        if let direction = filters.direction {
            parts.append(direction == "in" ? "money in" : "money out")
        }
        if let text = filters.text, !text.isEmpty {
            parts.append("text: \(text.joined(separator: ", "))")
        }
        return parts.isEmpty ? nil : "Only: \(parts.joined(separator: " · "))"
    }

    /// `signed · sends Authorization · corrections skipped`.
    public var facts: String {
        [
            hasSecret ? "signed" : "not signed",
            hasHeader ? "sends \(headerName ?? "a header")" : nil,
            includesCorrections ? "corrections included" : "corrections skipped",
            openClaw?.agent.map { "agent \($0)" },
        ].compactMap(\.self).joined(separator: " · ")
    }

    /// Why nothing arrives. Nil when all is well.
    public func problem(_ values: Values, now: Date) -> String? {
        var problems: [String] = []
        if !unreadable.isEmpty {
            problems.append(
                "Purser cannot read this webhook's \(unreadable.joined(separator: " and ")): "
                    + "nothing is sent until you set them again.")
        }
        if let failingSince {
            let lost =
                givenUp == 0
                ? "" : "; \(values.count(givenUp, "delivery", "deliveries")) given up"
            problems.append(
                "Its receiver has not accepted a delivery since "
                    + "\(values.time(failingSince, now: now))\(lost).")
        }
        return problems.isEmpty ? nil : problems.joined(separator: " ")
    }
}

/// A type of event, with how often it happened lately.
public struct EventType: Hashable, Sendable, Identifiable, Decodable {
    public let type: String
    let lately: Int
    let hasFacts: Bool
    public var id: String { type }

    private enum CodingKeys: String, CodingKey {
        case type
        case lately = "last_30_days"
        case hasFacts = "has_facts"
    }

    public var words: String { "\(lately) in 30 days\(hasFacts ? "" : " · no facts to filter on")" }
}

/// What came of sending one event to a webhook.
public struct WebhookDelivery: Hashable, Sendable, Identifiable, Decodable {
    public let id: String
    let status: String
    public let attempts: Int
    let response: Int?
    public let lastAttempt: Date?
    let skipped: Date?

    private enum CodingKeys: String, CodingKey {
        case id, status, attempts
        case response = "response_status"
        case lastAttempt = "last_attempt_at"
        case skipped = "skipped_at"
    }

    public var state: String {
        if skipped != nil { return "skipped: unreadable" }
        return switch status {
        case "delivered", "failed": status
        default: attempts > 0 ? "retrying" : "waiting"
        }
    }

    public var isFailure: Bool { skipped != nil || status == "failed" }
    /// The status the receiver answered with.
    public var answer: String { response.map { "\($0)" } ?? "none" }
}

/// What the receiver said to a test.
public struct WebhookTest: Hashable, Sendable, Decodable {
    let delivered: Bool
    let response: Int?
    let error: String?

    private enum CodingKeys: String, CodingKey {
        case delivered, error
        case response = "response_status"
    }

    public var words: String {
        guard let response else { return "Test not delivered: \(error ?? "no answer")." }
        return "Test sent: the receiver answered \(response)"
            + (delivered ? "." : " (not a success).")
    }
}
