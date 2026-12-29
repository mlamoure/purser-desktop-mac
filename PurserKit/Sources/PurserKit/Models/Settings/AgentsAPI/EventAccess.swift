import Foundation

/// An address an agent asked to have events sent to.
public struct ReceiverRequest: Hashable, Sendable, Identifiable, Decodable {
    public let id: String
    public let origin: String
    public let token: String
    let status: String
    let asks: Int
    let firstAsked: Date

    private enum CodingKeys: String, CodingKey {
        case id, origin, status, asks
        case token = "token_name"
        case firstAsked = "first_asked_at"
    }

    /// Not decided yet. A dismissed one can still be allowed.
    public var isWaiting: Bool { status == "pending" }

    public var allowQuestion: String { "Send events to this address?" }

    /// The whole address: its end says whose it is, and the agent chose it.
    public var allowDetail: String {
        "\(origin)\n\nThe token “\(token)” asked for it. Check the address to its end: events can "
            + "carry amounts, dates and accounts."
    }

    /// `First asked Today 6:02 AM, 3 times so far.`
    public func asked(_ values: Values, now: Date) -> String {
        "First asked \(values.time(firstAsked, now: now))"
            + (asks > 1 ? ", \(asks) times so far." : ".")
    }
}

/// An agent's subscription to one event.
public struct EventSubscription: Hashable, Sendable, Identifiable, Decodable {
    public let id: String
    public let event: String
    public let token: String
    public let origin: String
    public let renewBy: Date
    let arguments: [String: JSONValue]
    let lastDelivery: Date?
    let lastError: String?
    let heldSince: Date?
    let unreadable: Int
    let skipped: Int

    private enum CodingKeys: String, CodingKey {
        case id, event, origin, arguments
        case token = "token_name"
        case renewBy = "expires_at"
        case lastDelivery = "last_delivery_at"
        case lastError = "last_error"
        case heldSince = "held_since"
        case unreadable = "events_unreadable"
        case skipped = "events_skipped"
    }

    /// `account: Checking · days: 3`. Nil when it has none.
    public var details: String? {
        arguments.isEmpty
            ? nil
            : arguments.sorted { $0.key < $1.key }
                .map { "\($0.key): \($0.value.plain)" }.joined(separator: " · ")
    }

    public func delivered(_ values: Values, now: Date) -> String {
        lastDelivery.map { values.time($0, now: now) } ?? "none yet"
    }

    /// What Purser could not do for it. Nil when all is well.
    public func problem(_ values: Values, now: Date) -> String? {
        var problems: [String] = []
        if let lastError { problems.append("failing: \(lastError)") }
        if let heldSince {
            problems.append(
                "Held since \(values.time(heldSince, now: now)): Purser cannot read this "
                    + "subscription, so nothing is sent. It resumes with nothing missed when the "
                    + "agent renews it or every Purser process runs with the current key, and "
                    + "ends after 24 hours otherwise.")
        }
        if unreadable > 0 {
            problems.append(
                values.count(unreadable, "event", "events")
                    + " cannot be read yet: retried for a day.")
        }
        if skipped > 0 {
            problems.append(
                values.count(skipped, "event", "events") + " skipped: "
                    + (skipped == 1 ? "it" : "they") + " could not be read.")
        }
        return problems.isEmpty ? nil : problems.joined(separator: " ")
    }

    public var endQuestion: String { "End \(token)'s subscription to \(event)?" }
}

extension JSONValue {
    fileprivate var plain: String {
        switch self {
        case .null: "none"
        case .bool(let value): value ? "true" : "false"
        case .number(let value): "\(value)"
        case .string(let value): value
        case .array(let items): items.map(\.plain).joined(separator: ", ")
        case .object(let members):
            members.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.plain)" }
                .joined(separator: ", ")
        }
    }
}

/// An address, as far as these panes need to know it.
enum Receiver {
    /// Scheme, host and port, with the scheme's own port filled in. Nil when it is no address.
    static func origin(_ address: String) -> String? {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: text),
            let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(),
            !host.isEmpty, ["http", "https"].contains(scheme)
        else { return nil }
        return "\(scheme)://\(host):\(parts.port ?? (scheme == "https" ? 443 : 80))"
    }

    /// The addresses in a text field, one a line or with commas between them, each once.
    static func origins(_ text: String) throws -> [String] {
        var found: [String] = []
        for address in text.split(whereSeparator: { $0.isWhitespace || $0 == "," }) {
            guard let parts = URLComponents(string: String(address)),
                parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
                parts.user == nil, parts.password == nil, parts.query == nil,
                parts.fragment == nil, ["", "/"].contains(parts.path)
            else {
                throw SettingsProblem(
                    "Each origin needs an HTTPS host and optional port, without a path, query or "
                        + "fragment.")
            }
            let port = parts.port.flatMap { $0 == 443 ? nil : ":\($0)" } ?? ""
            let origin = "https://\(host.lowercased())\(port)"
            if !found.contains(origin) { found.append(origin) }
        }
        return found
    }
}

/// Settings › Agents & API › Events, in the web's words.
public enum EventWords {
    public static let intro =
        "An event is something that happens in your ledger: a bill that is late, a budget line "
        + "that goes over, a bank login that needs you. Purser can send events out in two ways."
    public static let subscriptions =
        "Event subscriptions are set up by an agent, through its token, when you ask it to watch "
        + "for something. You only allow the address it sends to."
    public static let webhooks =
        "Webhooks are set up by you, here. You choose the events and the address."
    public static let polling =
        "An agent can also ask Purser what has happened since it last asked. That needs nothing "
        + "set up and is not listed here. An event can carry amounts, dates and accounts, so have "
        + "events sent only to an address you trust."
    public static let subscriptionsHelp =
        "Purser sends an agent's events only to an address you have allowed. When your agent asks "
        + "for a new one, it appears under Waiting for you with an Allow button. A subscription "
        + "belongs to the token that made it: it ends when that token is revoked, and lapses "
        + "unless the agent renews it."
    public static let waitingHelp =
        "An agent asked Purser to send events to an address that is not allowed yet. Allow it "
        + "only if you recognise the address as your agent platform's. Nothing is sent there "
        + "until you do, and the agent then subscribes again."
    public static let originsHelp =
        "Your agent platform's receiver, not Purser's own address. Allowing a request above adds "
        + "it here, or type each one: an exact https origin (scheme, host and port), with commas "
        + "between them. The receiver may be on your home network."
    public static let noSubscriptions = "No agent has a subscription."
    public static let endConsequence = "Its receiver is told it ended."
    public static let webhooksHelp =
        "You choose the events, any filters, and the address to post them to: a program you run, "
        + "or your OpenClaw gateway, which hands each event to an agent. A webhook's body also "
        + "carries the payee and the bank's description."
    public static let noWebhooks = "No webhooks yet."
    public static let noDeliveries = "Nothing sent yet."
}
