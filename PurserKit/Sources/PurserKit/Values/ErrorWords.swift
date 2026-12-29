import Foundation

/// Why something failed, in a sentence a person can act on. A refusal the server explains is told
/// in the server's own words.
public struct ErrorWords: Hashable, Sendable {
    public let sentence: String
    /// The server's or the system's own text, for Show Details. Nil when it would say no more.
    public let details: String?
    /// Whether signing in again on this Mac is what helps.
    public let signInAgain: Bool

    public init(_ error: any Error) {
        guard let error = error as? PurserError else {
            // An error of the app's own says what it means.
            let own = (error as? any LocalizedError)?.errorDescription
            sentence = own.map(Self.asSentence) ?? "Something went wrong. Try again."
            details = own == nil ? String(describing: error) : nil
            signInAgain = false
            return
        }
        switch error {
        case .unreachable(let why):
            sentence =
                "Purser could not reach your server. Check the network connection and try again."
            details = why.isEmpty ? nil : why
        case .localNetworkDenied:
            sentence =
                "macOS does not let Purser reach devices on your local network. Allow Purser in "
                + "System Settings › Privacy & Security › Local Network."
            details = nil
        case .untrusted(let why):
            sentence =
                "This Mac does not trust your server's certificate. Connect again with a new "
                + "connection link from Purser."
            details = why.isEmpty ? nil : why
        case .identityChanged(let pinned, let presented):
            sentence = "This server's identity changed since it was paired. Re-pair this server."
            details = "expected \(pinned), presented \(presented ?? "none")"
        case .signedOut(let message):
            sentence = "The server ended this sign-in. Sign in again."
            details = message.isEmpty ? nil : message
        case .refused(_, Self.signInAgainCode, _, _, _):
            // The server's text sends the person to the web app, which cannot approve a sign-in
            // that already exists.
            sentence = Self.signInAgainSentence
            details = nil
        case .refused(let status, let code, let message, _, _):
            sentence =
                Self.explains(status, code, message)
                ? Self.asSentence(message) : Self.meaning(of: status)
            let answer = "The server answered \(status)" + (code.map { " (\($0))" } ?? "")
            details = message.isEmpty ? "\(answer)." : "\(answer): \(message)"
        case .unreadable(let what):
            sentence =
                "Purser could not read the server's answer. Try again; if it keeps happening, "
                + "copy the logs for a bug report."
            details = what
        }
        signInAgain =
            switch error {
            case .signedOut, .refused(_, Self.signInAgainCode, _, _, _): true
            default: false
            }
    }

    /// A sign-in made before Purser asked whether an app may use the person's own permissions.
    private static let signInAgainCode = "browser_sign_in_required"

    private static let signInAgainSentence =
        "This device signed in before it was allowed to use your account's permissions. Sign in "
        + "again on this device and choose Allow."

    /// Not the words a web framework has for an unknown address, nor a permission named by its
    /// scope ("requires scope: admin").
    private static func explains(_ status: Int, _ code: String?, _ message: String) -> Bool {
        switch (status, message) {
        case (_, ""), (404, "Not Found"), (405, "Method Not Allowed"): false
        case (403, _): code != nil
        default: true
        }
    }

    private static func meaning(of status: Int) -> String {
        switch status {
        case 403: "Your account does not have permission for this. Ask an administrator."
        case 404, 405:
            "This server does not offer this. It may run an older Purser release."
        case 409: "Something changed in the meantime. Reload and try again."
        case 429: "The server asks to wait before trying again."
        case 500...: "The server could not answer just now. Try again in a moment."
        default: "The server refused this request."
        }
    }

    /// A capital first letter and a full stop.
    static func asSentence(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let end = text.last.map { ".!?".contains($0) } ?? true
        return text.prefix(1).uppercased() + text.dropFirst() + (end ? "" : ".")
    }
}
