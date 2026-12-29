import Foundation

/// The server's Plaid keys and links, for an administrator.
public struct PlaidStatus: Hashable, Sendable {
    /// One link, which Plaid calls an Item.
    public struct Item: Hashable, Sendable, Identifiable {
        /// The connection's ID.
        public let id: String
        public let institution: String?
        public let environment: String?
        /// Nil while it is active.
        public let problem: String?
        let linkedAt: Date?
        let billed: [String]
        let consentEnds: Date?

        init(_ item: JSONValue) {
            id = item.text("connection_id") ?? ""
            institution = item.text("institution")
            environment = item.text("environment")
            problem = item.text("status").flatMap { $0 == "active" ? nil : $0 }
            linkedAt = item.moment("linked_at")
            billed = item.texts("billed_products")
            consentEnds = item.moment("consent_expires_at")
        }

        public var name: String { institution ?? "Unknown institution" }

        /// When it was linked and what Plaid bills for it.
        public func words(_ values: Values) -> String {
            let products = billed.isEmpty ? "nothing on it yet" : billed.joined(separator: ", ")
            var words = "Linked \(values.time(linkedAt)). Plaid bills for \(products)."
            if let consentEnds {
                words += " Consent expires \(values.day(LedgerDay(consentEnds, in: .gmt)))."
            }
            return words
        }
    }

    public let hasClientID: Bool
    public let hasSecret: Bool
    public let isConfigured: Bool
    public let environment: String?
    public let items: [Item]
    let linked: Int
    let unexchanged: Int
    /// A link this person started that still waits for them.
    public let waiting: String?

    init(_ status: JSONValue) {
        hasClientID = status.flag("client_id_set")
        hasSecret = status.flag("secret_set")
        isConfigured = status.flag("configured")
        environment = status.text("environment")
        items = status.list("items").map(Item.init)
        linked = status["counts"]?.number("linked") ?? 0
        unexchanged = status["counts"]?.number("unexchanged") ?? 0
        waiting = status.list("sessions").first {
            $0.text("purpose") == "new" && $0.text("state") == "waiting"
        }?.text("id")
    }

    public static let environments = ["sandbox", "production"]

    public static func name(environment: String?, _ values: Values) -> String {
        environment.map { values.choice(.plaidEnvironment, $0) } ?? "an unknown environment"
    }

    /// What is saved. The keys themselves are never shown again.
    public func keyWords(_ values: Values) -> String {
        if isConfigured {
            return "Plaid keys for \(Self.name(environment: environment, values)) are saved. "
                + "Purser never shows them again; enter both to replace them."
        }
        guard hasClientID || hasSecret else { return "No Plaid keys saved." }
        return "\(hasClientID ? "A client ID" : "A secret") is saved, but not both."
    }

    /// The keys can go only once nothing uses them.
    public var canRemoveKeys: Bool { (hasClientID || hasSecret) && items.isEmpty }

    /// Purser's own count of the Items it made. Only Plaid knows the real one.
    public func estimate(_ values: Values) -> String {
        var words =
            "Purser has linked \(linked) Plaid \(linked == 1 ? "Item" : "Items") in "
            + "\(Self.name(environment: environment, values)) (an estimate: every link you start "
            + "can use one of a Trial plan's 10 Items for good, and removing one does not give it "
            + "back). The Plaid Dashboard has the real count."
        if unexchanged > 0 {
            words +=
                " \(unexchanged) link \(unexchanged == 1 ? "session" : "sessions") ended without "
                + "finishing after you reached your bank; each may have used an Item."
        }
        return words
    }

    static func test(_ result: JSONValue, _ values: Values) -> String {
        let place = name(environment: result.text("environment"), values)
        if result.flag("ok") { return "Plaid accepted these keys in \(place)." }
        let code = result.text("error_code").map { " (\($0))" } ?? ""
        return "Plaid refused these keys in \(place)\(code)."
    }

    static func removed(_ result: JSONValue, name: String) -> String {
        let accounts = result.texts("unmapped_accounts")
        let names = PathNames([(path: String, name: String)]())
        return
            (result.text("plaid") == "already_gone"
            ? "Plaid no longer had \(name); Purser stopped syncing it."
            : "Removed \(name) from Plaid.")
            + (accounts.isEmpty
                ? ""
                : " These accounts keep their history and no longer sync: "
                    + "\(accounts.map(names.name).joined(separator: ", ")).")
    }

    public static let dashboard = URL(string: "https://dashboard.plaid.com/")!
    public static let keysHelp =
        "Optional. Bring your own Plaid keys to link a brokerage through Plaid; SimpleFIN stays "
        + "your default bank feed."
    public static let linkWarning =
        "Starting a link can use one of your Plaid Items for good, even if you do not finish it. "
        + "On a Trial plan, removing it later does not give the Item back."
    public static let linkConsent =
        "I understand that starting this link can use one Item."
    public static let repairInstead =
        "Already linked? Repair it instead: linking it again uses another Item."
    public static let removalWarning =
        "On a paid plan, removing is the only way to stop this Item's Plaid subscription. On a "
        + "Trial plan it does not give the Item back. Its accounts keep their history and stop "
        + "syncing."
}

/// One visit to Plaid's page, from its start to its end.
public struct PlaidSession: Hashable, Sendable {
    public let id: String
    let state: String
    let institution: String?
    let outcome: String?
    let expiresAt: Date?

    init(_ session: JSONValue) {
        id = session.text("id") ?? ""
        state = session.text("state") ?? ""
        institution = session.text("institution")
        outcome = session.text("outcome")
        expiresAt = session.moment("expires_at")
    }

    public var isWaiting: Bool { state == "waiting" }

    public func words(_ values: Values) -> String {
        let name = institution ?? "the institution"
        switch state {
        case "waiting":
            return "You sign in on Plaid's or your bank's own page; Purser never sees your "
                + "password. The link works until \(values.time(expiresAt))."
        case "linked": return "Linked \(name): its accounts are listed, ready to map."
        case "repaired": return "Repaired \(name): it syncs again."
        case "exited": return "The link was closed before it finished. Nothing was linked."
        case "expired":
            return "The link expired before it finished. Start a new one when you are ready."
        case "duplicate":
            return "\(institution ?? "This login") is already linked: use Repair on it instead."
        case "failed": return "The link failed\(outcome.map { " (\($0))" } ?? "")."
        default: return "The link ended: \(state)."
        }
    }

    /// The page to open, only where it is Plaid's own. Whoever has the address can finish the
    /// sign-in, so it is opened and never kept.
    static func page(_ session: JSONValue) -> URL? {
        guard let text = session.text("url"), let parts = URLComponents(string: text),
            parts.scheme == "https", parts.host == "secure.plaid.com", parts.port == nil,
            parts.user == nil, parts.password == nil
        else { return nil }
        return parts.url
    }
}
