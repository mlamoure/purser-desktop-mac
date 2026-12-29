import Foundation

/// A webhook as its form edits it. The secret fields start empty, and an empty one keeps what is
/// stored. Printing it never shows them.
public struct WebhookDraft: Hashable, Sendable, Redacted {
    /// The one that is edited. Nil for a new one.
    public let original: Webhook?
    public let kind: Webhook.Kind

    public var url = ""
    public var allEvents = true
    public var events: Set<String> = []
    public var account = ""
    public var category = ""
    public var least = ""
    public var most = ""
    /// `in`, `out`, or empty for either.
    public var direction = ""
    public var text = ""
    public var includesCorrections = false
    public var headerName = Self.usualHeader
    public var agent = ""
    public var channel = ""
    public var to = ""
    public var instruction = ""
    // Secrets. What is typed takes the place of what is stored.
    public var secret = ""
    public var removesSecret = false
    public var headerValue = ""
    public var removesHeader = false
    public var token = ""
    /// The person entered again what the server could not read.
    public var enteredAgain = false

    static let usualHeader = "Authorization"

    public init(new kind: Webhook.Kind) {
        original = nil
        self.kind = kind
        allEvents = kind == .generic
    }

    public init(editing webhook: Webhook) {
        original = webhook
        kind = webhook.kind
        url = webhook.url
        allEvents = webhook.eventTypes.contains("*")
        events = Set(webhook.eventTypes).subtracting(["*"])
        account = webhook.filters?.account ?? ""
        category = webhook.filters?.category ?? ""
        least = webhook.filters?.minAmount ?? ""
        most = webhook.filters?.maxAmount ?? ""
        direction = webhook.filters?.direction ?? ""
        text = webhook.filters?.text?.joined(separator: ", ") ?? ""
        includesCorrections = webhook.includesCorrections
        headerName = webhook.headerName ?? Self.usualHeader
        agent = webhook.openClaw?.agent ?? ""
        channel = webhook.openClaw?.channel ?? ""
        to = webhook.openClaw?.to ?? ""
        instruction = webhook.openClaw?.instruction ?? ""
    }

    var secrets: [String] { [secret, headerValue, token] }

    // MARK: What it waits for

    /// The address now names another host, and what was given for the old one must not go there.
    private var movesCredential: Bool {
        guard let original else { return false }
        let carries = kind == .openClaw || original.hasHeader
        return carries && Receiver.origin(url) != Receiver.origin(original.url)
    }

    private var isGivenAgain: Bool {
        kind == .openClaw ? !token.isEmpty : !headerValue.isEmpty || removesHeader
    }

    public var movedWarning: String? {
        guard movesCredential else { return nil }
        return kind == .openClaw
            ? "The address moves to another host: enter the hook token again, so the one given "
                + "for the old host is not sent to the new one."
            : "The address moves to another host: enter the header value again, or remove the "
                + "header, so the value given for the old host is not sent to the new one."
    }

    /// The confirmation that takes the place of what the server cannot read. Nil when it can.
    public var unreadable: String? {
        guard let stored = original?.unreadable, !stored.isEmpty else { return nil }
        return "Purser cannot read this webhook's stored \(stored.joined(separator: " and ")), so "
            + "the fields show blank. I have entered them again, and saving replaces what is "
            + "stored."
    }

    /// Saving would send a credential to a host it was not given for, or blanks over what cannot
    /// be read.
    public var isBlocked: Bool {
        (unreadable != nil && !enteredAgain) || (movesCredential && !isGivenAgain)
    }

    // MARK: What it sends

    /// The body of the request. Throws a sentence when something is missing.
    func body() throws -> JSONValue {
        guard Receiver.origin(url) != nil else {
            throw SettingsProblem("Enter a valid receiver URL.")
        }
        guard !isBlocked else {
            throw SettingsProblem(movedWarning ?? unreadable ?? "Check the form values.")
        }
        let sendsAll = allEvents && kind == .generic
        guard sendsAll || !events.isEmpty else {
            throw SettingsProblem("Select at least one event type.")
        }
        var body: [String: JSONValue] = [
            "url": .string(Self.trim(url)),
            "event_types": sendsAll ? ["*"] : .array(events.sorted().map(JSONValue.string)),
            "filters": filters,
            "include_corrections": .bool(includesCorrections),
        ]
        if original == nil { body["kind"] = .string(kind.rawValue) }
        switch kind {
        case .openClaw: body["openclaw"] = try openClaw()
        case .generic:
            if removesSecret {
                body["secret"] = .null
            } else if !secret.isEmpty {
                body["secret"] = .string(secret)
            }
            if let header { body["auth_header"] = header }
        }
        return .object(body)
    }

    private var filters: JSONValue {
        var filters: [String: JSONValue] = [:]
        for (key, value) in [
            ("account", account), ("category", category), ("min_amount", least),
            ("max_amount", most), ("direction", direction),
        ] where !Self.trim(value).isEmpty {
            filters[key] = .string(Self.trim(value))
        }
        let terms = text.split { $0 == "," || $0.isNewline }.map { Self.trim(String($0)) }
            .filter { !$0.isEmpty }
        if !terms.isEmpty { filters["text"] = .array(terms.map(JSONValue.string)) }
        return filters.isEmpty ? .null : .object(filters)
    }

    /// Nil leaves the stored one alone.
    private var header: JSONValue? {
        if removesHeader { return .null }
        let name = Self.trim(headerName).isEmpty ? Self.usualHeader : Self.trim(headerName)
        if !headerValue.isEmpty {
            return ["name": .string(name), "value": .string(headerValue)]
        }
        // The stored value under another name.
        let isRenamed = original?.hasHeader == true && name != original?.headerName
        return isRenamed ? ["name": .string(name)] : nil
    }

    private func openClaw() throws -> JSONValue {
        guard original != nil || !token.isEmpty else {
            throw SettingsProblem("Enter the hook token.")
        }
        var body: [String: JSONValue] = [:]
        for (key, value) in [
            ("agent_id", agent), ("channel", channel), ("to", to), ("instruction", instruction),
        ] {
            body[key] = Self.trim(value).isEmpty ? .null : .string(Self.trim(value))
        }
        if !token.isEmpty { body["token"] = .string(token) }
        return .object(body)
    }

    private static func trim(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What the chosen events would have cost, for OpenClaw.
    public func charge(_ types: [EventType]) -> String {
        guard !events.isEmpty else {
            return "Choose the events to send. Every event sent starts an agent turn, which your "
                + "model provider charges for."
        }
        let fired = types.filter { events.contains($0.type) }.reduce(0) { $0 + $1.lately }
        return "These events fired \(fired) \(fired == 1 ? "time" : "times") in the last 30 days "
            + "(before filters): each one would have started an agent turn, which your model "
            + "provider charges for."
    }
}

/// The webhook form, in the web's words.
public enum WebhookWords {
    public static let gatewayHelp =
        "Purser posts to its agent hook, /hooks/agent. Turn hooks on in OpenClaw first."
    public static let keepHelp = "Stored encrypted and never shown. Leave empty to keep it."
    public static let tokenHelp =
        "OpenClaw's hooks.token: anyone holding it can start agent turns, so use one for nothing "
        + "else."
    public static let recipientHelp =
        "With a recipient: where OpenClaw sends the agent's answer."
    public static let secretHelp = "Signs each body (X-Purser-Signature, HMAC-SHA256)."
    public static let headerHelp =
        "Sent with every delivery, for a receiver that checks a token (Bearer ...)."
    public static let httpWarning =
        "A token or header value sent to an http:// address can be read by anyone on the way. "
        + "Purser takes an http address with one only when it is written as a private IP, "
        + "localhost, a single-label name, or a name under .local, .internal or .home.arpa; it "
        + "does not check where the name resolves, so use https unless you know it stays on your "
        + "network."
    public static let filtersHelp =
        "Every filter you set must hold. An event that does not carry what a filter looks at is "
        + "not sent: with an amount filter, only events that have an amount are sent."
    public static let directionHelp =
        "On the account above when one is set: a transfer into checking is money in for checking. "
        + "A transfer between your own accounts is neither in nor out otherwise."
    public static let textHelp = "Any of these, separated by commas."
    public static let corrections =
        "Also send every correction (each reversal and replacement written when a posted row is "
        + "edited, split, voided or restored, even for rows this webhook was already told about)"
    public static let correctionsHelp =
        "Without it, a webhook announces a row once, when it first matches, if the row was first "
        + "posted after the webhook was added and within the last 7 days. So a bank transaction "
        + "categorized a day later is sent then, marked as a correction; an edit of a row already "
        + "sent, or old history categorized today, is not."
}
