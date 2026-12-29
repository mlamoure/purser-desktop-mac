import Foundation

/// A long-lived credential for an agent or an integration, without its value.
public struct APIToken: Hashable, Sendable, Identifiable, Decodable {
    public let id: String
    public let name: String
    /// `api`, or `session` for a sign-in, which Devices shows.
    let kind: String
    public let scopes: [String]
    public let created: Date
    public let lastUsed: Date?
    public let expires: Date?

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, scopes
        case created = "created_at"
        case lastUsed = "last_used_at"
        case expires = "expires_at"
    }

    public func isExpired(at now: Date) -> Bool { expires.map { $0 <= now } ?? false }
}

/// A token's value, which the server gives once. Printing it never shows it, and nothing but the
/// sheet that shows it may keep it.
public struct OneTimeToken: Sendable, Redacted {
    public let value: String
}

/// What a token may do.
public enum TokenScope: String, CaseIterable, Sendable {
    case read, write, admin

    public var help: String {
        switch self {
        case .read: "Read everything (accounts, transactions, reports)"
        case .write:
            "Act for you: create and edit transactions, rules, scheduled transactions and matches "
                + "(audited, reversible)"
        case .admin: "Manage users, tokens, connections"
        }
    }
}

/// When a new token stops working.
public enum TokenExpiry: Int, CaseIterable, Sendable {
    case never = 0
    case month = 30
    case quarter = 90
    case year = 365

    public var words: String {
        switch self {
        case .never: "Never"
        case .month: "30 days"
        case .quarter: "90 days"
        case .year: "1 year"
        }
    }

    public func date(from now: Date) -> Date? {
        self == .never ? nil : now.addingTimeInterval(TimeInterval(rawValue) * 86_400)
    }
}

/// A token to create.
public struct NewToken: Hashable, Sendable {
    public var name = ""
    /// Read and write are what an agent is recommended.
    public var scopes: Set<TokenScope> = [.read, .write]
    public var expiry = TokenExpiry.never
    /// The token whose integration it goes on with. Nil for a new integration.
    public var replaces: String?

    public init() {}

    /// Why it cannot be created yet. Nil when it can.
    public var hint: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Enter a token name."
        }
        return scopes.isEmpty ? "Choose at least one scope." : nil
    }

    func body(at now: Date) -> JSONValue {
        var body: [String: JSONValue] = [
            "name": .string(name.trimmingCharacters(in: .whitespacesAndNewlines)),
            "scopes": .array(
                TokenScope.allCases.filter(scopes.contains).map { .string($0.rawValue) }),
        ]
        if let date = expiry.date(from: now) {
            body["expires_at"] = .string(Timestamps().encode(date))
        }
        if let replaces { body["replaces_token_id"] = .string(replaces) }
        return .object(body)
    }
}

/// Settings › Agents & API › Tokens, in the web's words.
public enum TokenWords {
    public static let help = "Long-lived credentials for agents and integrations (MCP, scripts)."
    public static let none = "No API tokens yet."
    public static let member =
        "Only an admin can create API tokens; the admin who gives you one can tell you the "
        + "address agents connect to. You can sign out your other browsers and apps under Devices."
    public static let advice =
        "For agents, the recommended scopes are read + write: your agent acts for you. Every "
        + "write it makes is attributed to its token in the audit log and can be reversed, and "
        + "when it acts on its own idea it proposes instead, so you decide. A token with the "
        + "admin scope can create other tokens, so give admin only to something you trust with "
        + "everything."
    public static let replaceHelp =
        "The new credential keeps the same integration in audit history. Update the integrator, "
        + "then revoke the old credential; it remains valid until you do."
    public static let newIntegration = "New integration"
    public static func replace(_ name: String) -> String { "Replace credential for \(name)" }
    public static let once = "Copy it now — shown exactly once:"
    /// The web says it where a server is set up; here it is under every new token.
    public static let pasted =
        "A token pasted to an agent is also kept in that conversation and sent to the agent's "
        + "model provider. If you lose it, create a new one under Settings, Agents & API."
    public static let connect = "Connect an agent with it:"
    public static func revoke(_ name: String) -> String { "Revoke the token “\(name)”?" }
    public static let revokeConsequence =
        "Anything using it loses access immediately. This cannot be undone."
    public static let revokeFailed = "Could not revoke"
}
