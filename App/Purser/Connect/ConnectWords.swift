import Foundation
import PurserKit

/// What the Connect window says. The sentences about a failure are `ConnectFlow`'s own.
enum ConnectWords {
    static let connectADevice =
        "Settings → Agents & API → Signed-in devices → Connect a device"

    // MARK: Link

    static let linkLabel = "Connection link or server address"
    static let linkHelp =
        "In Purser on the web, open \(connectADevice). Open the link on this Mac, or paste it here."
    /// Nobody can sign in on the web there yet, so the web has no link to give.
    static let newServerHelp =
        "For a new server, run “purser admin connect-link” on the machine Purser runs on, and open "
        + "or paste the link it prints. With Docker Compose:"
    static let linkCommand = "docker compose exec purser purser admin connect-link"
    /// Said before the system asks (DESIGN.md §3, item 8).
    static let localNetwork =
        "If your server is on your local network, macOS asks whether Purser may find devices "
        + "there. Purser needs it to reach the server."
    /// What `ConnectFlow` names when the local network is refused.
    static let localNetworkSetting = "Privacy & Security › Local Network"
    static let clipboard = "There is a link on the clipboard."

    static func replaces(_ server: String) -> String {
        "This Mac is connected to \(server). Purser for Mac connects to one server at a time, so "
            + "connecting to another signs this Mac out there."
    }

    static func contacting(_ server: String?) -> String {
        "Contacting \(server ?? "the server")…"
    }

    // MARK: Confirm

    static func isThisYours(_ server: String) -> String { "Is this your Purser at \(server)?" }
    static let compare =
        "Purser for Mac will trust only this certificate authority for this server. Compare the "
        + "fingerprint with the one “purser admin connect-link” prints on the machine Purser runs "
        + "on. If they differ, do not continue."
    static let systemTrust = "Issued by an authority this Mac trusts"
    static let compareAddress =
        "Any web page can open a connection link. Continue only if this is your server's address."

    // MARK: Sign in

    static func signInTo(_ server: String) -> String { "Sign in to \(server)" }
    static let deviceHelp =
        "Shown in Purser under Settings → Agents & API → Signed-in devices."
    static func signInHelp(_ server: String) -> String {
        "Your browser opens Purser at \(server). Sign in there as you always do, with your "
            + "password or your single sign-on, and allow this device."
    }
    /// The browser opens the same address, where the fingerprint does not count (DESIGN.md §3,
    /// item 4).
    static let unknownToBrowser =
        "Your browser does not know this server's certificate. If it shows a warning, stop there: "
        + "do not go past it, and do not type your password. Give Purser a trusted HTTPS address "
        + "first, with a reverse proxy or Tailscale, and connect this Mac with its new link."
    static let trustedAddress = "Give Purser a Trusted HTTPS Address"
    static let trustedAddressPage = URL(
        string: "https://mlamoure.github.io/purser/how-to/docker-compose/"
            + "#https-for-the-purser-apps")!
    static func signInHelpUnknown(_ server: String) -> String {
        "Your browser opens Purser at \(server). If it shows no warning, sign in there with your "
            + "password or your single sign-on, and allow this device."
    }
    static func waiting(_ server: String) -> String {
        "Waiting for your browser… Finish signing in to \(server) there."
    }
    static let waitingHelp =
        "No browser window? Open it again, or copy the sign-in link into the browser you use."
    static let copied = "Copied. Paste it into your browser."
    static let memoryOnly =
        "The sign-in could not be stored in the Keychain. You will have to sign in again after "
        + "Purser quits."

    // MARK: Trouble

    static func signingIn(_ server: String) -> String { "Signing in to \(server)…" }
    static func offline(_ server: String) -> String { "Could not connect to \(server)" }
    static let identityChanged = "This server's identity changed"
    static func identityHelp(_ server: String) -> String {
        "The server at \(server) did not present the certificate authority this app is paired "
            + "with, so Purser for Mac will not talk to it. If Purser was reinstalled or its "
            + "database reset, re-pair with a new link: open \(connectADevice), or run “purser "
            + "admin connect-link” on the machine Purser runs on, which also works while nobody "
            + "can sign in there. If not, someone or something may be intercepting the connection, as some hotel and guest Wi-Fi "
            + "networks do: do not re-pair, and try again on a network you trust."
    }

    static let codeHelp = "Set a password with a one-time code: a forgotten one, or your first."
    static func versions(_ problem: VersionProblem) -> String {
        if problem.server == nil { return "The server's version cannot be read" }
        return problem.updatesApp ? "Purser for Mac needs an update" : "The server needs an update"
    }

    // MARK: Sign out

    static func signOut(_ server: String) -> String { "Sign out of \(server)?" }
    static let signOutHelp =
        "Purser's windows close. This Mac stays paired with the server, so you can sign in again."
    static func stillListed(_ server: String) -> String {
        "This Mac is signed out, but \(server) could not be told. The device stays listed there "
            + "until you sign it out in Settings → Agents & API → Signed-in devices."
    }

    /// "0 1 2 3, 4 5 6 7": VoiceOver would read a group as a number or a word.
    static func spoken(fingerprint groups: String) -> String {
        groups.split(separator: " ").map { group in
            group.map(String.init).joined(separator: " ")
        }.joined(separator: ", ")
    }
}
