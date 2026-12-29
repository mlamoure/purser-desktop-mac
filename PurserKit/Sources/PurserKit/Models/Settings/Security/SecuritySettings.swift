import Foundation

/// What the Security pane shows of the server's settings (`GET /config`): only the fields it uses,
/// and never the client secret, which the server does not send.
public struct SecuritySettings: Hashable, Sendable, Decodable {
    public let signOn: SignOnSettings
    public let encryption: EncryptionState
    private let limits: [SessionLimit: Int]

    private enum Keys: String, CodingKey {
        case values, encryption
        case isSecretSet = "oidc_client_secret_set"
        case issuer = "oidc_issuer"
        case clientID = "oidc_client_id"
        case isEnabled = "oidc_enabled"
        case addsUnknown = "oidc_auto_provision"
        case sessionDays = "session_ttl_days"
        case idleHours = "session_idle_hours"
        case appDays = "grant_ttl_days"
    }

    public init(from decoder: any Decoder) throws {
        let config = try decoder.container(keyedBy: Keys.self)
        let values = try config.nestedContainer(keyedBy: Keys.self, forKey: .values)
        encryption = try config.decode(EncryptionState.self, forKey: .encryption)
        signOn = SignOnSettings(
            isEnabled: try values.decode(Bool.self, forKey: .isEnabled),
            issuer: try values.decodeIfPresent(String.self, forKey: .issuer),
            clientID: try values.decodeIfPresent(String.self, forKey: .clientID),
            isSecretSet: try config.decode(Bool.self, forKey: .isSecretSet),
            addsUnknown: try values.decode(Bool.self, forKey: .addsUnknown))
        limits = [
            .session: try values.decode(Int.self, forKey: .sessionDays),
            .idle: try values.decode(Int.self, forKey: .idleHours),
            .app: try values.decode(Int.self, forKey: .appDays),
        ]
    }

    /// How many days or hours the server has for a limit.
    public subscript(limit: SessionLimit) -> Int { limits[limit] ?? limit.range.lowerBound }
}

/// How long a sign-in lasts, for everyone.
public enum SessionLimit: String, CaseIterable, Identifiable, Sendable {
    case session = "session_ttl_days"
    case idle = "session_idle_hours"
    case app = "grant_ttl_days"

    public var id: Self { self }

    public var label: String {
        switch self {
        case .session: "Session lifetime"
        case .idle: "Idle timeout"
        case .app: "App lifetime when unused"
        }
    }

    public var unit: String { self == .idle ? "hours" : "days" }

    /// What the server takes.
    public var range: ClosedRange<Int> {
        switch self {
        case .session: 1...365
        case .idle: 1...720
        case .app: 1...3650
        }
    }

    /// The number in what was typed. Nil when the server would not take it.
    public func value(_ text: String) -> Int? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(text).flatMap { range.contains($0) ? $0 : nil }
    }

    public var problem: String {
        "\(label) must be between \(range.lowerBound) and \(range.upperBound) \(unit)."
    }

    /// What to ask before a limit gets shorter. Nil when it does not.
    func question(from old: Int, to new: Int) -> SettingsQuestion? {
        guard new < old else { return nil }
        let time = "\(new) \(new == 1 ? String(unit.dropLast()) : unit)"
        let detail =
            switch self {
            case .session:
                "It applies to everyone's next browser sign-in, which then ends after \(time). "
                    + "Browsers that are signed in now keep the end they have."
            case .idle:
                "Every browser that has not used Purser for \(time) is signed out at once, for "
                    + "everyone. Apps stay signed in."
            case .app:
                "It applies to everyone's apps from the next time each is used: one that then goes "
                    + "unused for \(time) is signed out."
            }
        return SettingsQuestion(
            title: "Shorten the \(name) to \(time)?", detail: detail, action: "Shorten")
    }

    /// Its label inside a sentence.
    private var name: String { label.prefix(1).lowercased() + label.dropFirst() }

    public static let help =
        "How long a sign-in lasts, for everyone. A browser's lasts the session lifetime; an app's "
        + "(a native Purser client) lasts until it goes unused for the app lifetime. Each person "
        + "sees and signs out their own devices under Devices."
}

/// The encryption of the server's database.
public struct EncryptionState: Hashable, Sendable, Decodable {
    let isActive: Bool
    let isCanaryRead: Bool
    public let fingerprint: String
    /// When an administrator confirmed that they stored the key. Nil until then, and only until
    /// then does the server still show it.
    public let keySaved: Date?
    /// What is encrypted, in the server's words, one phrase each.
    public let scopes: [String]

    private enum CodingKeys: String, CodingKey {
        case isActive = "field_encryption_active"
        case isCanaryRead = "canary_ok"
        case fingerprint = "key_fingerprint"
        case keySaved = "key_acknowledged_at"
        case scopes = "encrypted_scopes"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        isActive = try values.decode(Bool.self, forKey: .isActive)
        isCanaryRead = try values.decode(Bool.self, forKey: .isCanaryRead)
        fingerprint = try values.decode(String.self, forKey: .fingerprint)
        keySaved = try values.decodeIfPresent(Date.self, forKey: .keySaved)
        scopes = try values.decodeIfPresent([String].self, forKey: .scopes) ?? []
    }

    public var isOn: Bool { isActive }
    /// `On`, or `Check failed`.
    public var status: String { isOn ? "On" : "Check failed" }

    public var explanation: String {
        isOn
            ? "Payee names, descriptions, memos, schedule names and the audit trail are encrypted "
                + "inside the database with this instance's key. Amounts, dates and categories "
                + "stay readable, so reports and dashboards can add them up."
            : "Purser could not read back its test value with the current key. Check that "
                + "PURSER_ENCRYPTION_KEY (or its key file) holds the key this database was set up "
                + "with."
    }

    public func savedLine(_ values: Values) -> String {
        "Key saved by an administrator: \(keySaved.map { values.time($0) } ?? "not yet")."
    }

    public var check: String {
        "Key fingerprint \(fingerprint) · self-check (canary) "
            + (isCanaryRead ? "passed." : "failed.")
    }

    public static let readable =
        "The rest stays readable in the database, which adds it up, sorts it and looks things up "
        + "by it: amounts, quantities, prices, dates and statuses; the names of accounts, "
        + "categories, budgets and securities; the bank's account ids, and a Plaid link's bank "
        + "name, account names and last digits; people's names, email addresses and single "
        + "sign-on ids; the names of tokens and devices; webhook addresses; settings that are not "
        + "secret; and who did what kind of thing, and when. The reporting views that tools such "
        + "as Grafana read hold only readable values. Encrypting the database's own files is up "
        + "to whoever runs the server; Purser cannot check it."
}

/// The server's encryption key, shown until an administrator confirms that they stored it.
/// Printing it never shows it, and nothing but the sheet that shows it may keep it.
public struct EncryptionKey: Sendable, Redacted {
    public let value: String
    public let fingerprint: String

    public init(value: String, fingerprint: String) {
        self.value = value
        self.fingerprint = fingerprint
    }
}
