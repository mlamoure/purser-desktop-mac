import Foundation

/// What a new server is told to create its first administrator. Nothing keeps it once it is sent.
public struct AdministratorDraft: Hashable, Sendable, Redacted {
    public var setupCode = ""
    public var email = ""
    public var password = ""

    public init() {}

    /// Why it cannot be sent yet. Nil when it can.
    public var hint: String? {
        if setupCode.cleaned.isEmpty { return "Enter the setup code." }
        if email.cleaned.isEmpty { return "Enter your email." }
        // The server counts code points.
        return password.unicodeScalars.count < PasswordWords.minimum
            ? "The password needs at least \(PasswordWords.minimum) characters." : nil
    }

    /// The email stays: it is no secret, and a code that was mistyped is not its fault.
    public mutating func forgetSecrets() { (setupCode, password) = ("", "") }
}

/// A new password chosen with a one-time code. Nothing keeps it once it is sent.
public struct PasswordReset: Hashable, Sendable, Redacted {
    public var email = ""
    public var code = ""
    public var new = ""
    public var again = ""

    public init(email: String = "") { self.email = email }

    /// Why it cannot be sent yet, in the web's words. Nil when it can.
    public var hint: String? {
        if email.cleaned.isEmpty { return "Enter your email." }
        if code.cleaned.isEmpty { return "Enter the one-time code." }
        if new.unicodeScalars.count < PasswordWords.minimum {
            return "The new password needs at least \(PasswordWords.minimum) characters."
        }
        return new == again ? nil : "The two passwords are not the same."
    }

    public mutating func forgetSecrets() { (code, new, again) = ("", "", "") }

    var body: JSONValue {
        [
            "email": .string(email.cleaned), "code": .string(code.cleaned),
            // A space at its end is a part of it.
            "new_password": .string(new),
        ]
    }
}

/// The browser session a server opens for whoever sets it up or uses a one-time code. The app signs
/// in through the browser like always, so it ends this one at once and never uses or keeps it.
struct TemporarySession: Redacted {
    fileprivate let token: String

    /// Nil when the answer opened none.
    init?(_ headers: HTTPURLResponse) {
        guard let url = headers.url, let line = headers.value(forHTTPHeaderField: "Set-Cookie"),
            let cookie = HTTPCookie.cookies(
                withResponseHeaderFields: ["Set-Cookie": line], for: url
            )
            .last(where: { $0.name == "purser_session" && !$0.value.isEmpty })
        else { return nil }
        token = cookie.value
    }
}

/// The few calls a server takes from somebody who is not signed in.
extension ServerConnection {
    private struct SetupStatus: Decodable {
        let isNeeded: Bool

        enum CodingKeys: String, CodingKey { case isNeeded = "setup_needed" }
    }

    /// Whether the server has no administrator yet.
    func needsSetup() async throws -> Bool {
        let answer = try await send(.get("/auth/setup/status"), timeout: 15)
        if let refusal = PurserError(answer) { throw refusal }
        return try answer.decode(SetupStatus.self).isNeeded
    }

    /// The help page for a forgotten password, if the server names one that a browser may open.
    func passwordHelp() async throws -> URL? {
        let answer = try await send(.get("/auth/methods"), timeout: 15)
        if let refusal = PurserError(answer) { throw refusal }
        let address = try answer.decode(JSONValue.self).text("forgot_password_url")
        return address.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
    }

    enum Created: Equatable {
        /// `sessionEnded` is whether the server confirmed that the temporary session is gone.
        case new(sessionEnded: Bool)
        /// Somebody else was first.
        case alreadySetUp
    }

    func createAdministrator(_ draft: AdministratorDraft) async throws -> Created {
        let (code, email) = (draft.setupCode.cleaned, draft.email.cleaned)
        let request = APIRequest.json(
            "POST", "/auth/setup",
            [
                "email": .string(email), "password": .string(draft.password),
                "setup_code": .string(code),
            ])
        let (answer, headers) = try await confirmed(SetupWords.setupLost) {
            try await reply(to: request, timeout: 60)
        }
        switch answer.status {
        case 201: return .new(sessionEnded: await end(TemporarySession(headers)))
        case 409: return .alreadySetUp
        case 403, 429:
            throw SettingsProblem.words(of: answer, hiding: [code, draft.password])
                ?? SettingsProblem(answer.status == 403 ? SetupWords.wrongCode : SetupWords.wait)
        case 422: throw SettingsProblem(SetupWords.checkAdministrator)
        default: throw SettingsProblem(SetupWords.setupLost)
        }
    }

    /// Returns whether the server confirmed that the temporary session is gone.
    func setPassword(_ reset: PasswordReset) async throws -> Bool {
        let request = APIRequest.json("POST", "/auth/password/reset", reset.body)
        let (answer, headers) = try await confirmed(SetupWords.resetLost) {
            try await reply(to: request, timeout: 60)
        }
        switch answer.status {
        case 200: return await end(TemporarySession(headers))
        case 403, 429:
            throw SettingsProblem.words(of: answer, hiding: [reset.code.cleaned, reset.new])
                ?? SettingsProblem(answer.status == 403 ? SetupWords.wrongReset : SetupWords.wait)
        case 422: throw SettingsProblem(SetupWords.checkReset)
        default: throw SettingsProblem(SetupWords.resetLost)
        }
    }

    /// Without an answer nobody knows whether it was done, and the sentence says so.
    private func confirmed<T>(_ lost: String, _ send: () async throws -> T) async throws -> T {
        do { return try await send() } catch PurserError.unreachable, PurserError.unreadable {
            throw SettingsProblem(lost)
        }
    }

    /// The server takes the session's value as a token too, so no cookie is ever sent.
    private func end(_ session: TemporarySession?) async -> Bool {
        guard let session else { return false }
        let request = APIRequest(method: "POST", path: "/auth/logout")
        guard let answer = try? await send(request, token: session.token, timeout: 15) else {
            return false
        }
        // 401: it had already ended.
        return (200..<300).contains(answer.status) || answer.status == 401
    }
}

extension SettingsProblem {
    /// The server's own words for a refusal. Nil when it gave none, or when a secret that was sent
    /// is in them: a code can come back written another way.
    fileprivate static func words(
        of answer: APIAnswer, hiding secrets: [String]
    ) -> SettingsProblem? {
        guard case .refused(_, _, let message, _, _)? = PurserError(answer),
            !message.cleaned.isEmpty
        else { return nil }
        func bare(_ text: String) -> String {
            text.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        let isClean = secrets.allSatisfy { secret in
            // A real code and a password have eight or more. Fewer are in any sentence.
            secret.count < PasswordWords.minimum
                || !message.contains(secret)
                    && (bare(secret).isEmpty || !bare(message).contains(bare(secret)))
        }
        return isClean ? SettingsProblem(ErrorWords.asSentence(message)) : nil
    }
}
