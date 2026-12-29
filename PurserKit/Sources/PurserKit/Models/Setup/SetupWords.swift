import Foundation

/// What setting up a server and a one-time code say, in the web's words.
public enum SetupWords {
    public static let welcome = "Welcome to Purser"
    public static let intro =
        "Set up your server in six steps. You can connect your bank and AI agent now or later."

    // MARK: Create admin

    public static let codeHelp =
        "Purser printed this code in its log when it started, so that only someone with access to "
        + "the server can set it up. If an AI agent installed Purser for you, it gave you the code "
        + "with this address. To see it yourself, run this in the folder that holds "
        + "docker-compose.yml:"
    public static let codeCommand = "docker compose logs purser | grep setup_code"
    public static let codeShape =
        "The code is the 16 letters and digits after setup_code. Capitals and hyphens do not "
        + "matter. With the Helm chart, the same line is in the API pod's log, with your release's "
        + "name for purser:"
    public static let codeCommandHelm = "kubectl logs deploy/purser-api | grep setup_code"
    public static let created =
        "The admin account is created. Sign in with it in your browser to go on with the setup."
    public static let alreadySetUp =
        "This server has already been set up. Use an existing account to sign in."
    /// Its answer was lost, so nobody knows whose account it is.
    public static let maybeCreated =
        "This server is set up now, but its answer was lost. The account may be the one you just "
        + "made: sign in with the email address and password you chose."
    public static let unanswered =
        "Could not check whether this server needs setup. You can still sign in with an existing "
        + "account."
    /// The server could not be told to end the session it opened.
    public static let sessionLeft =
        "Purser could not confirm that the temporary session this opened was closed. Check "
        + "Settings → Devices after you sign in."

    static let wrongCode = "The server refused the setup code. Check the code in the server's log."
    static let wait = "Too many attempts. Wait before trying again."
    static let checkAdministrator = "Check the setup code, email and password."
    static let setupLost =
        "Could not confirm the result. Check your connection before trying again."

    // MARK: Encryption key

    public static let keyHelp =
        "Purser encrypts your archived bank data and the narrative layer — payees, descriptions, "
        + "memos, schedule names, and your audit trail — with this key (PURSER_ENCRYPTION_KEY or "
        + "its key file). Purser shows it only until you confirm you have stored it. Store it in "
        + "your password manager now — without it, that data is unrecoverable."

    // MARK: Bank feed

    public static let tokenHelp =
        "Get a setup token from SimpleFIN Bridge (Bridge → Connections → “Get setup token”) and "
        + "paste it below. The token is exchanged once; the resulting access URL is stored "
        + "encrypted."
    public static let bridge = URL(string: "https://bridge.simplefin.org")!
    public static let feedConnected = "SimpleFIN is connected."
    /// The token was taken, so it cannot be used again: only the fetch is.
    public static let feedUnfetched =
        "SimpleFIN is connected, and its accounts are not fetched yet."
    public static let plaid =
        "Add your Plaid keys and link an institution in Settings → Connections once setup is done."
    public static let comingSoon = "Coming soon"

    // MARK: Accounts, history, agent

    public static let mapHelp =
        "Each bank account becomes a Purser account; transactions import from the "
        + "already-archived fetch the moment you map it."
    public static let noAccounts = "SimpleFIN has not sent any bank account yet."
    public static let historyHelp =
        "Bring history in from a Quicken for Mac data file, a QIF file or a bank's CSV export. You "
        + "can do this later from the File menu."
    public static let agentHelp =
        "Purser speaks MCP. This mints an API token with read + write scopes: your agent acts for "
        + "you. Every write it makes is recorded in the audit log and can be reversed; when it "
        + "acts on its own idea it proposes instead, so you decide. It can never grant itself more "
        + "access."
    public static let agentLater =
        "You can mint or revoke tokens any time from Settings, under Agents & API, on the Tokens "
        + "tab."
    public static let agentName = "agent"
    public static let agentConnected = "Your agent has a token."

    // MARK: One-time code

    public static let resetHelp =
        "Enter your email, the one-time code you were given and a password of your choice. Nobody "
        + "else sees the password."
    public static let resetSource =
        "No code yet, or it has expired? Get one from an administrator of this Purser (Settings, "
        + "Users, Reset password), or on the computer Purser runs on:"
    public static let resetCommand =
        "docker compose exec purser purser reset-password you@example.com"
    public static let resetConsequence =
        "This signs you out everywhere; then you sign in here with your new password. API tokens "
        + "keep working."
    public static let resetDone = "Password changed. Sign in with your new password."

    static let wrongReset =
        "That email and code do not match, or the code was used, replaced or has expired."
    static let checkReset = "Check your email, the one-time code and the password's length."
    static let resetLost =
        "Could not confirm whether the password changed. Try signing in with your new password "
        + "before using another code."
}
