import Foundation

/// The sentences `ConnectStep` carries.
enum Words {
    static let browserTookTooLong =
        "The browser did not come back within ten minutes. Sign in again when you are ready."
    static let refusedInBrowser = "The sign-in was refused in the browser."
    static let codeRefused = "The server did not accept this sign-in. Sign in again."
    static let keychainUnreadable =
        "The sign-in stored in the Keychain could not be read. Sign in again to continue."

    static let oneAtATime =
        "Another connection link was opened. Finish or cancel this first."
    /// The reason in `PurserError.unreachable` when the server has no TLS version this app speaks.
    static let tooOldTLS = "its connection security is older than TLS 1.3"

    static func stopped(host: String) -> String {
        "Connecting to \(host) was stopped. This Mac is still signed in there."
    }

    /// For a link while another server is paired. It may be anyone's, so what it claims about a
    /// certificate is no warning about a connection.
    static func linkFailed(_ error: any Error, host: String) -> ConnectProblem {
        if case PurserError.identityChanged = error {
            return .other(
                "The server at \(host) did not present the certificate authority in that link, so "
                    + "nothing was changed.")
        }
        return problem(error, host: host, isNew: true)
    }

    static func otherAuthority(host: String) -> String {
        "That link names another certificate authority than the one this Mac trusts for \(host), so "
            + "nothing was changed. If your server has a new one, choose Re-pair and open the link "
            + "again."
    }

    static func signedOut(host: String) -> String {
        "You were signed out of \(host): this device was signed out in Purser, or its sign-in "
            + "expired. Sign in again to continue."
    }

    private static let connectADevice =
        "Settings → Agents & API → Signed-in devices → Connect a device"
    /// Also for a server where nobody can sign in on the web yet.
    private static let orCommand =
        "or run “purser admin connect-link” on the machine Purser runs on"

    /// `isNew` is for a server that is not paired yet.
    static func problem(_ error: any Error, host: String, isNew: Bool = false) -> ConnectProblem {
        let sentence = sentence(error, host: host, isNew: isNew)
        return switch error {
        case PurserError.localNetworkDenied: .localNetworkDenied(sentence)
        case DiscoveryProblem.version(let problem): .version(problem)
        default: .other(sentence)
        }
    }

    private static func sentence(_ error: any Error, host: String, isNew: Bool) -> String {
        switch error {
        case let error as LinkProblem: link(error)
        case let error as DiscoveryProblem: discovery(error, host: host)
        case let error as PurserError: server(error, host: host, isNew: isNew)
        default: "Purser could not connect to \(host)."
        }
    }

    private static func link(_ problem: LinkProblem) -> String {
        switch problem {
        case .empty: "Paste the connection link from Purser, or your server's address."
        case .notAConnectLink: "That is not a Purser connection link or a server address."
        case .noServer: "That does not name a server address."
        case .plainHTTP:
            "Purser for Mac connects over HTTPS only, never plain http://, on any network. In "
                + "Purser, open \(connectADevice), \(orCommand), and use that link: it has "
                + "Purser's HTTPS address."
        case .damagedFingerprint:
            "The link's certificate fingerprint is damaged. Copy the link again."
        }
    }

    private static func discovery(_ problem: DiscoveryProblem, host: String) -> String {
        switch problem {
        case .notPurser:
            "\(host) answered, but not as a Purser server that apps can sign in to. Check the "
                + "address, and that Purser is up to date there."
        case .otherIssuer(let issuer):
            "The server at \(host) calls itself \(issuer.hostLine). Check Purser's public address."
        case .plainIssuer:
            "The server at \(host) gives an address without HTTPS as its own. Check Purser's public "
                + "address, and that Purser trusts the proxy in front of it."
        case .unreadableIssuer:
            "What the server at \(host) gives as its own address is not one, so Purser for Mac will "
                + "not connect. Check Purser's public address."
        case .otherEndpoint:
            "The server at \(host) sends sign-ins to another address, so Purser for Mac will not "
                + "connect."
        case .noPKCE:
            "The server at \(host) does not offer the secure sign-in Purser for Mac needs."
        case .version(let problem): problem.sentence
        }
    }

    private static func server(_ error: PurserError, host: String, isNew: Bool) -> String {
        switch error {
        case .localNetworkDenied:
            "macOS does not let Purser reach devices on your local network, and \(host) is on it. "
                + "Allow Purser in System Settings › Privacy & Security › Local Network."
        case .untrusted(let why):
            "This Mac does not trust the certificate of \(host) (\(why))."
                + (isNew
                    ? " If your Purser uses its own certificate, connect with its link: open "
                        + "\(connectADevice), \(orCommand)." : "")
        case .identityChanged(_, let presented):
            "The server at \(host) did not present the certificate authority in this link, so "
                + "Purser for Mac will not connect."
                + (presented.map { " It presented \($0)." } ?? "")
                + " Get the link again: open \(connectADevice), \(orCommand). If it still fails, "
                + "something may be intercepting the connection."
        case .unreachable(tooOldTLS):
            "The connection security of \(host) is too old for Purser for Mac, which needs TLS 1.3. "
                + "Turn on TLS 1.3 in the proxy in front of Purser, then try again."
        case .unreachable(let why): "\(host) did not answer (\(why))."
        case .signedOut: signedOut(host: host)
        case .refused(let status, _, _, _, _): "\(host) answered with an error (\(status))."
        case .unreadable: "\(host) gave an answer this app cannot read."
        }
    }
}
