import Foundation
import PurserAPI

/// Someone with an account on the server, as the Users pane lists them.
public struct ListedUser: Identifiable, Hashable, Sendable {
    public enum Role: String, CaseIterable, Sendable {
        case member, admin
    }

    public let id: String
    public let email: String
    /// The server's word: `member`, `admin`, or one of a later server.
    public let role: String
    public let created: Date
    let hasPassword: Bool
    let hasSignOn: Bool
    /// Who the sign-on is linked through. Nil for a link from before Purser recorded it.
    let issuer: String?
    /// Until when their one-time code works. While there is one, no password of theirs does.
    let codeEnds: Date?

    init(
        id: String, email: String, role: String, created: Date, hasPassword: Bool,
        hasSignOn: Bool = false, issuer: String? = nil, codeEnds: Date? = nil
    ) {
        self.id = id
        self.email = email
        self.role = role
        self.created = created
        self.hasPassword = hasPassword
        self.hasSignOn = hasSignOn
        self.issuer = issuer
        self.codeEnds = codeEnds
    }

    init(_ user: Components.Schemas.UserOut) {
        self.init(
            id: user.id, email: user.email, role: user.role, created: user.createdAt,
            hasPassword: user.hasPassword, hasSignOn: user.hasOidc, issuer: user.oidcIssuer,
            codeEnds: user.passwordResetExpiresAt)
    }

    // MARK: How they sign in

    /// The Auth column: `password`, `oidc`, `code not used yet`, `code expired`.
    public func ways(now: Date) -> [String] {
        var ways: [String] = []
        if hasPassword, codeEnds == nil { ways.append("password") }
        if hasSignOn { ways.append("oidc") }
        if let codeEnds { ways.append(codeEnds <= now ? "code expired" : "code not used yet") }
        return ways
    }

    /// What to know about their one-time code. Nil without one.
    public func codeNote(_ values: Values, now: Date) -> String? {
        guard let codeEnds else { return nil }
        return codeEnds <= now
            ? "Their last one-time code expired unused. If they cannot sign in, choose Reset "
                + "Password… for a new one."
            : "They have a one-time code, which works until \(values.time(codeEnds))."
    }

    /// The sentence VoiceOver reads for the row.
    public func spoken(_ values: Values, now: Date) -> String {
        var parts = [email, role]
        let ways = ways(now: now)
        parts.append(ways.isEmpty ? "no sign-in yet" : ways.joined(separator: ", "))
        if let codeEnds, codeEnds > now { parts.append("works until \(values.time(codeEnds))") }
        parts.append("created \(values.time(created))")
        return parts.joined(separator: ", ")
    }

    // MARK: What can be done

    public enum Action: Hashable, Sendable {
        case changePassword, resetPassword, unlinkSignOn
    }

    /// `me` is the signed-in person's email. The server holds each email once, whatever its case.
    public func actions(me: String?) -> [Action] {
        let isMe = me?.lowercased() == email.lowercased()
        var actions: [Action] = []
        if hasPassword { actions.append(isMe ? .changePassword : .resetPassword) }
        if hasSignOn { actions.append(.unlinkSignOn) }
        return actions
    }

    /// `Linked through https://…`
    public var linkNote: String? { issuer.map { "Linked through \($0)" } }

    public var resetQuestion: SettingsQuestion {
        SettingsQuestion(
            title: "Reset the password of \(email)?",
            detail:
                "Their old password stops working and they are signed out everywhere, at once. You "
                + "get a one-time code to give them, and they choose a new password with it. "
                + "Their API tokens keep working.",
            action: "Reset Password")
    }

    public var unlinkQuestion: SettingsQuestion {
        let link = linkNote.map { " \($0)." } ?? ""
        return SettingsQuestion(
            title: "Unlink SSO for \(email)?",
            detail:
                "Their next SSO sign-in with this verified email links the account again, from any "
                + "identity.\(link)",
            action: "Unlink SSO")
    }
}

/// A one-time code the server just issued, for a person just added or for a reset. It is in the
/// server's answer only, so it is gone when the sheet that shows it closes. Printing it never
/// shows it.
public struct IssuedCode: Sendable, Redacted {
    public enum Reason: Sendable {
        case added, reset
    }

    public let reason: Reason
    public let email: String
    public let code: String
    /// Where they use it.
    public let address: String
    public let ends: Date

    init(reason: Reason, email: String, code: String, address: String, ends: Date) {
        self.reason = reason
        self.email = email
        self.code = code
        self.address = address
        self.ends = ends
    }

    /// Nil for someone who signs in only through SSO, who gets no code.
    init?(_ created: Components.Schemas.UserCreated) {
        guard let code = created.resetCode, let address = created.resetUrl,
            let ends = created.expiresAt
        else { return nil }
        self.init(reason: .added, email: created.email, code: code, address: address, ends: ends)
    }

    init(_ issued: Components.Schemas.PasswordResetIssued, for email: String) {
        self.init(
            reason: .reset, email: email, code: issued.resetCode, address: issued.resetUrl,
            ends: issued.expiresAt)
    }

    public var title: String { "One-time code for \(email), shown once:" }

    /// What became of their password, and what to do with the code.
    public var handOver: String {
        let password =
            reason == .reset
            ? "Their old password no longer works, and they were signed out everywhere."
            : "They have no password until they use this code."
        return "\(password) Give them this code and this address:"
    }

    public func explanation(_ values: Values) -> String {
        "There they enter their email, the code and a password of their choice; you never see the "
            + "password. The code works once, until \(values.time(ends)). If it expires or gets "
            + "lost, choose Reset Password… on their row for a new one."
    }
}

/// A change whose answer was lost: it may have happened, and its one-time code is then gone.
public enum LostAnswer: LocalizedError, Hashable, Sendable {
    case adding(String)
    case resetting(String)

    public var title: String {
        switch self {
        case .adding(let email): "\(email) may have been added."
        case .resetting(let email): "The password of \(email) may have been reset."
        }
    }

    public var errorDescription: String? {
        switch self {
        case .adding:
            "Purser did not get the server's answer. If they are in the list, their one-time code "
                + "is lost: choose Reset Password… on their row for a new code. If they are not, "
                + "add them again."
        case .resetting:
            "Purser did not get the server's answer. Their old password may no longer work, and if "
                + "there is a one-time code, it is lost. Reset it again for a new code."
        }
    }
}
