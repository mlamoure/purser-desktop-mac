import Foundation

/// Single sign-on as the server has it.
public struct SignOnSettings: Hashable, Sendable {
    /// Whether the issuer, the client ID and the secret are all set.
    public let isEnabled: Bool
    public let issuer: String?
    public let clientID: String?
    public let isSecretSet: Bool
    /// Whether someone unknown who signs in becomes a member.
    public let addsUnknown: Bool

    public var status: String { isEnabled ? "Enabled" : "Disabled" }

    public static let help =
        "Log in via an OpenID Provider (e.g. Authentik). Enabled once issuer, client ID, and "
        + "client secret are all set. Whoever has a password can always log in with it."

    /// What the provider must be told, from the address Purser gives as its own.
    public static func redirectAddress(_ publicAddress: String) -> String {
        var address = publicAddress
        while address.hasSuffix("/") { address.removeLast() }
        return address + "/auth/oidc/callback"
    }

    public static func words(addsUnknown: Bool) -> String {
        addsUnknown
            ? "Auto-provision as member (verified email only)"
            : "Refused — pre-create users here (recommended)"
    }
}

/// What is typed in the sign-on sheet. The secret starts empty, whether or not there is one, and
/// is sent only when it is typed. Printing it shows nothing of what is typed, which may be the
/// secret, in the wrong field too.
public struct SignOnDraft: Sendable, Redacted {
    public var issuer: String
    public var clientID: String
    public var secret = ""
    public var addsUnknown: Bool
    private let original: SignOnSettings

    public init(_ settings: SignOnSettings) {
        original = settings
        issuer = settings.issuer ?? ""
        clientID = settings.clientID ?? ""
        addsUnknown = settings.addsUnknown
    }

    /// What to send: only what changed. An empty issuer or client ID is taken away; an empty
    /// secret leaves the one there is. Nil when there is nothing to save.
    var changes: JSONValue? {
        var body: [String: JSONValue] = [:]
        for (key, typed, had) in [
            ("oidc_issuer", issuer, original.issuer),
            ("oidc_client_id", clientID, original.clientID),
        ] {
            let typed = Self.trimmed(typed)
            if typed != (had ?? "") { body[key] = typed.isEmpty ? .null : .string(typed) }
        }
        if !sentSecret.isEmpty { body["oidc_client_secret"] = .string(sentSecret) }
        if addsUnknown != original.addsUnknown { body["oidc_auto_provision"] = .bool(addsUnknown) }
        return body.isEmpty ? nil : .object(body)
    }

    /// The secret as it is sent, which is how a refusal could repeat it.
    var sentSecret: String { Self.trimmed(secret) }

    public var hasChanges: Bool { changes != nil }

    /// What to ask before saving: people sign in through what this changes. Nil when they do not.
    public var question: SettingsQuestion? {
        let (issuer, clientID) = (Self.trimmed(issuer), Self.trimmed(clientID))
        let isElsewhere = issuer != original.issuer ?? "" || clientID != original.clientID ?? ""
        guard original.isEnabled, isElsewhere || !sentSecret.isEmpty else { return nil }
        let locked =
            "People who sign in only through single sign-on have no password, and you cannot give "
            + "them a one-time code. That includes you, if you have no password here."
        if issuer.isEmpty || clientID.isEmpty {
            return SettingsQuestion(
                title: "Turn off single sign-on?",
                detail: "\(locked) They can no longer sign in once their present sign-in ends.",
                action: "Turn Off")
        }
        guard isElsewhere else {
            return SettingsQuestion(
                title: "Replace the client secret?",
                detail: "\(locked) If the provider does not accept the new secret, they can no "
                    + "longer sign in once their present sign-in ends.",
                action: "Replace")
        }
        return SettingsQuestion(
            title: "Change how everyone signs in through single sign-on?",
            detail: "\(locked) If the provider does not accept the new values, or does not confirm "
                + "their email address, they can no longer sign in once their present sign-in ends.",
            action: "Change")
    }

    /// Why it cannot be saved without the client secret: Purser would send the one it has, which
    /// is another provider's, to the new one.
    public var secretProblem: String? {
        let issuer = Self.trimmed(issuer)
        guard original.isSecretSet, !issuer.isEmpty, sentSecret.isEmpty,
            Self.server(issuer) != original.issuer.map(Self.server)
        else { return nil }
        return "Enter the new provider's client secret. The one Purser has is for another provider."
    }

    /// Where an issuer is: its scheme, host and port.
    private static func server(_ issuer: String) -> String {
        guard let url = URLComponents(string: issuer), let host = url.host?.lowercased(),
            let scheme = url.scheme?.lowercased()
        else { return issuer }
        return "\(scheme)://\(host):\(url.port ?? (scheme == "https" ? 443 : 80))"
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
