import Foundation

/// The model that categorizes what no rule and no earlier choice covers: what the settings hold and
/// what the pane says of them.
public struct AISettings: Hashable, Sendable {
    public struct Disclosure: Hashable, Sendable {
        let when: String
        public let sends: [String]
    }

    /// `none`, `local`, `openai` or `anthropic`.
    public let provider: String
    public let address: String
    public let model: String
    public let timeout: Int
    public let dailyLimit: Int
    let minimumConfidence: Decimal
    public let hasKey: Bool
    let disclosures: [Disclosure]

    init(_ config: ServerConfig) {
        let values = config.values
        provider = values.text("ai_provider") ?? "none"
        address = values.text("ai_base_url") ?? ""
        model = values.text("ai_model") ?? ""
        timeout = values.number("ai_timeout_seconds") ?? 60
        dailyLimit = values.number("ai_daily_limit") ?? 200
        minimumConfidence =
            if case .number(let value)? = values["ai_min_confidence"] { value } else {
                0.7 as Decimal
            }
        hasKey = config.answer.flag("ai_api_key_set")
        disclosures = config.answer.list("ai_disclosure").map {
            Disclosure(when: $0.text("when") ?? "", sends: $0.texts("sends"))
        }
    }

    public var isOff: Bool { provider == "none" }

    public static let providers = ["none", "local", "openai", "anthropic"]
    public static let hostedAddress = "https://api.openai.com/v1"
    public static let localExample = "http://localhost:11434/v1"
    public static let limits = 0...10_000
    public static let timeouts = 5...600

    // MARK: Confidence

    /// To edit, beside its "%".
    public func confidence(_ values: Values) -> String { Self.percent(minimumConfidence, values) }

    /// A stored fraction as the percentage people read, to a tenth: `70`, `85.5`, and `85,5` in
    /// Germany.
    static func percent(_ fraction: Decimal, _ values: Values) -> String {
        (fraction * 100).rounded(to: 1).formatted(
            Decimal.FormatStyle(locale: values.locale).precision(.fractionLength(0...1)))
    }

    /// A typed percentage as the stored fraction. Nil unless it is 0 to 100 with at most one place.
    static func fraction(_ typed: String) -> Decimal? {
        var text = typed.cleaned
        if let last = text.last, "%٪".contains(last) { text = String(text.dropLast()).cleaned }
        // Either separator, and the digits of any script: nothing here has thousands.
        text = text.replacing(/[,٫]/, with: ".")
        text = text.map { $0.wholeNumberValue.map(String.init) ?? String($0) }.joined()
        guard text.wholeMatch(of: /[0-9]{1,3}(\.[0-9])?/) != nil,
            let percent = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")),
            percent <= 100
        else { return nil }
        return percent / 100
    }

    public static let confidenceProblem =
        "Minimum confidence must be a percentage from 0 to 100."
    public static let limitProblem = "Daily limit must be a whole number from 0 to 10000."
    public static let timeoutProblem = "Timeout must be a whole number of seconds, 5 to 600."

    // MARK: Words

    public static let help =
        "Optional: a model categorizes new transactions that no rule or earlier choice covers. "
        + "Purser is fully functional with this off. A local model keeps your transactions on your "
        + "own hardware."
    public static let limitHelp =
        "The most transactions Purser sends to the model in one day, by itself (newest first; the "
        + "rest are sent on a later day) and when an agent or app asks with an API token. Rules and "
        + "your earlier choices are not limited, and neither are transactions you send to the AI "
        + "yourself. 0 to 10000 (200 by default). 0 sends none. Each transaction is sent once per "
        + "model, so one the model could not place is not sent again after every sync."
    public static let confidenceHelp =
        "A guess below this is not applied: the transaction stays uncategorized, so it is flagged "
        + "for review. 0 to 100 (70 by default). A guess that a transaction is a transfer to one of "
        + "your accounts needs at least 85 whatever this says. Raise it when a small model guesses "
        + "too freely."
    public static let offNote =
        "AI categorization is off, so these apply once you choose a provider."
    public static let timeoutHelp =
        "How long to wait for one answer. A model on modest hardware can need 120 or more."

    /// Where the transactions go, and what that means.
    static func destination(_ provider: String) -> (to: String, after: String) {
        switch provider {
        case "local":
            (
                "the server at this address",
                "With a model on your own hardware, this stays on your network."
            )
        case "anthropic":
            ("Anthropic", "This leaves your network, and Anthropic's terms apply.")
        default:
            (
                "the service at this URL",
                "With a hosted service, this leaves your network and that provider's terms apply."
            )
        }
    }

    /// What Purser sends: a line that leads each list, and the list.
    public func sent(to provider: String) -> [(lead: String, items: [String])] {
        let to = Self.destination(provider).to
        return disclosures.map { ("\($0.when), Purser sends \(to):", $0.sends) }
    }

    public static func sentNote(_ provider: String) -> String {
        "Each request carries one transaction and nothing else: no balances, no other "
            + "transactions, and never your bank login. \(destination(provider).after)"
    }
}

/// Where the automatic pass stands today.
public struct AIStatus: Hashable, Sendable {
    let askedToday: Int
    let limit: Int
    /// Without a category, and the saved model was not asked yet.
    let waiting: Int
    /// The saved model was asked and could not say.
    let unplaced: Int

    init(_ status: JSONValue) {
        askedToday = status.number("asked_today") ?? 0
        limit = status.number("daily_limit") ?? 0
        waiting = status.number("waiting") ?? 0
        unplaced = status.number("unplaced") ?? 0
    }

    /// The days `waiting` transactions take. Nil when the limit lets none through.
    static func days(_ waiting: Int, limit: Int) -> Int? {
        limit > 0 ? (waiting + limit - 1) / limit : nil
    }

    public var lines: [String] {
        func transactions(_ count: Int) -> String {
            "\(count) \(count == 1 ? "transaction" : "transactions")"
        }
        var lines = ["\(askedToday) of \(limit) asked today."]
        let verb = waiting == 1 ? "is" : "are"
        if waiting == 0 {
            lines.append("No uncategorized transactions are waiting.")
        } else if let days = Self.days(waiting, limit: limit) {
            lines.append(
                "\(transactions(waiting)) with no category \(verb) waiting: about \(days) "
                    + "\(days == 1 ? "day" : "days") at this limit.")
        } else {
            lines.append(
                "\(transactions(waiting)) with no category \(verb) waiting, and none will be sent "
                    + "while the limit is 0.")
        }
        if unplaced > 0 {
            lines.append(
                "The model could not place \(transactions(unplaced)). They are not sent again "
                    + "unless you change the model: categorize them yourself, or send one to the AI "
                    + "from its register.")
        }
        return lines
    }

    /// Before a hosted provider is saved: how many transactions will leave, and how fast.
    static func willSend(_ provider: String, count: Int, limit: Int) -> String {
        let to = AISettings.destination(provider).to
        let lead =
            count == 1
            ? "1 transaction has no category yet. "
            : "\(count) transactions have no category yet. "
        guard let days = days(count, limit: limit) else {
            return lead + "With this provider saved, Purser would send them to \(to), but the "
                + "daily limit is 0, so none are sent until you raise it."
        }
        return lead + "With this provider saved, Purser sends them to \(to): up to \(limit) a "
            + "day, newest first, starting with the next bank sync"
            + (days > 1 ? " (about \(days) days)" : "")
            + ". To send fewer, lower the daily limit before you save."
    }
}

/// The provider sheet: a provider, its address, model and key, which only work together.
public struct AIProviderForm: Hashable, Sendable, Redacted {
    let saved: AISettings
    public var provider: String {
        didSet {
            guard provider != oldValue else { return }
            // What was typed for one provider is never sent to another.
            dropKey()
            // A local model never starts from the hosted address; a hosted service gets it back.
            if provider == "local", Self.bare(address) == AISettings.hostedAddress { address = "" }
            if provider == "openai", address.cleaned.isEmpty { address = AISettings.hostedAddress }
        }
    }
    public var address: String {
        // Nor to another server. Correcting the path keeps it.
        didSet { if Self.server(address) != Self.server(oldValue) { dropKey() } }
    }
    public var model: String
    public var key = "" {
        didSet { if !key.cleaned.isEmpty { lostKey = false } }
    }
    /// A typed key was dropped and none was typed since. Saved like this, the older saved key would
    /// go where the person meant the typed one to go.
    private var lostKey = false
    public var timeout: String

    init(_ saved: AISettings) {
        self.saved = saved
        provider = saved.provider
        address =
            Self.bare(saved.address) == AISettings.hostedAddress && saved.provider != "openai"
            ? "" : saved.address
        model = saved.model
        timeout = String(saved.timeout)
    }

    public var isOff: Bool { provider == "none" }
    public var hasAddress: Bool { provider == "local" || provider == "openai" }
    public var isKeyOptional: Bool { provider == "local" }

    private static func bare(_ address: String) -> String {
        var text = address.cleaned
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    private mutating func dropKey() {
        guard !key.isEmpty else { return }
        lostKey = lostKey || !key.cleaned.isEmpty
        key = ""
    }

    /// Who gets what is sent to an address: its scheme, host and port. What cannot be read as those
    /// is compared as it is.
    private static func server(_ address: String) -> [String] {
        let address = bare(address)
        guard let parts = URLComponents(string: address), let host = parts.host, !host.isEmpty,
            let scheme = parts.scheme?.lowercased()
        else { return [address] }
        let port = parts.port ?? ["http": 80, "https": 443][scheme]
        return [scheme, host.lowercased(), port.map(String.init) ?? ""]
    }

    /// The form names the saved provider at its saved address. Only there does a check use the
    /// saved key: it never goes to another address.
    static func isSame(_ provider: String, _ address: String, as saved: AISettings) -> Bool {
        provider == saved.provider
            && (provider == "anthropic" || bare(address) == bare(saved.address))
    }

    private var isSavedPlace: Bool { Self.isSame(provider, address, as: saved) }

    public var problem: (field: String, message: String)? {
        if isOff { return nil }
        if provider == "local", address.cleaned.isEmpty {
            return (
                "address",
                "A local model needs its server's base URL, for example "
                    + "\(AISettings.localExample)."
            )
        }
        if needsKeyAgain {
            return (
                "key", "Enter the key again for this \(hasAddress ? "address" : "provider")."
            )
        }
        return seconds == nil ? ("timeout", AISettings.timeoutProblem) : nil
    }

    private var needsKeyAgain: Bool { lostKey && !isSavedPlace }

    private var seconds: Int? {
        Int(wholeNumber: timeout).flatMap { AISettings.timeouts.contains($0) ? $0 : nil }
    }

    public var addressHelp: String {
        provider == "local"
            ? "Your server's OpenAI-compatible address, usually ending in /v1. If Purser runs in "
                + "Docker, localhost is the Purser container: use host.docker.internal or the "
                + "host's address."
            : "The service's OpenAI-compatible address."
    }

    /// What happens with the saved key. Said before Save, because saving a new address sends the
    /// key there.
    public var keyNote: String? {
        guard saved.hasKey, !isOff, key.cleaned.isEmpty, !needsKeyAgain else { return nil }
        if isSavedPlace {
            return isKeyOptional
                ? "A key is stored, and Purser sends it to this server. Clear it if your server "
                    + "needs none." : nil
        }
        let place = provider == "anthropic" ? "Anthropic" : address.cleaned
        return "Saving uses the saved API key at \(place.isEmpty ? "this address" : place): it "
            + "authorizes Purser to send your existing key and uncategorized transactions to the "
            + "new destination. Enter a new key or clear the saved one first if you do not want "
            + "that. Find Models and Test Connection check this one without a key."
    }

    /// How many transactions saving a hosted provider would send. Nil for a local one.
    public func willSend(_ status: AIStatus?) -> String? {
        guard provider == "openai" || provider == "anthropic", let status else { return nil }
        let isSaved = provider == saved.provider && model.cleaned == saved.model
        let count = isSaved ? status.waiting : status.waiting + status.unplaced
        return count > 0 ? AIStatus.willSend(provider, count: count, limit: status.limit) : nil
    }

    /// Asks about what the sheet holds. Nothing is saved by it.
    var check: JSONValue {
        var body: [String: JSONValue] = [
            "provider": .string(provider), "use_stored_key": .bool(isSavedPlace),
        ]
        if hasAddress { body["base_url"] = .string(address.cleaned) }
        if !model.cleaned.isEmpty { body["model"] = .string(model.cleaned) }
        if !key.cleaned.isEmpty { body["api_key"] = .string(key.cleaned) }
        if let seconds { body["timeout_seconds"] = .number(Decimal(seconds)) }
        return .object(body)
    }

    var changes: JSONValue {
        var body: [String: JSONValue] = ["ai_provider": .string(provider)]
        if !isOff {
            body["ai_model"] = model.cleaned.isEmpty ? .null : .string(model.cleaned)
            if let seconds { body["ai_timeout_seconds"] = .number(Decimal(seconds)) }
            if hasAddress { body["ai_base_url"] = .string(address.cleaned) }
            if !key.cleaned.isEmpty { body["ai_api_key"] = .string(key.cleaned) }
        }
        return .object(body)
    }
}

extension Int {
    /// Digits and nothing else: "7.5", "1e2" and "+7" are no whole numbers a person means.
    init?(wholeNumber text: String) {
        let text = text.cleaned
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        self.init(text)
    }
}
