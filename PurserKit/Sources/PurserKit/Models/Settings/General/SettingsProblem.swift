import Foundation

/// Why a write that carried a password, a token or another secret failed.
///
/// The server's own text can hold what was sent, so it is shown only where it cannot: never for a
/// password, and for the others only when none of the secrets is in it. There are no details.
public struct SettingsProblem: LocalizedError, Hashable, Sendable {
    public let sentence: String
    public var errorDescription: String? { sentence }

    init(_ sentence: String) { self.sentence = sentence }

    /// About a password: only the status is read.
    static func password(_ error: any Error) -> SettingsProblem {
        let words = ErrorWords(error)
        if words.signInAgain { return SettingsProblem(words.sentence) }
        guard case PurserError.refused(let status, _, _, _, _) = error else {
            return SettingsProblem(unconfirmed(error))
        }
        let sentence =
            switch status {
            case 403: "Check your current password."
            case 409: PasswordWords.ssoOnly
            case 422:
                "Check the form values. New passwords must have at least eight characters."
            case 429: "Too many attempts. Wait before trying again."
            default: lost
            }
        return SettingsProblem(sentence)
    }

    /// About a write that carried `secrets`.
    static func write(_ error: any Error, hiding secrets: [String]) -> SettingsProblem {
        if case PurserError.refused(_, _, let message, _, _) = error {
            // In the server's text: the sentence begins with a capital, the secret may not.
            let isClean = secrets.allSatisfy { $0.isEmpty || !message.contains($0) }
            return SettingsProblem(isClean ? ErrorWords(error).sentence : "Check the form values.")
        }
        return SettingsProblem(unconfirmed(error))
    }

    /// About a setting: the server's sentence, without the word its framework puts before it.
    static func setting(_ error: any Error) -> SettingsProblem {
        guard case PurserError.refused(let status, let code, let message, let wait, _) = error,
            message.hasPrefix(framework)
        else { return SettingsProblem(ErrorWords(error).sentence) }
        return SettingsProblem(
            ErrorWords(
                PurserError.refused(
                    status: status, code: code,
                    message: String(message.dropFirst(framework.count)), retryAfter: wait)
            ).sentence)
    }

    private static let framework = "Value error, "

    /// No answer came, so the write may have happened.
    private static func unconfirmed(_ error: any Error) -> String {
        switch error {
        case PurserError.unreachable, PurserError.unreadable: lost
        default: ErrorWords(error).sentence
        }
    }

    private static let lost =
        "Could not confirm the result. Check your connection and reload before retrying."
}
