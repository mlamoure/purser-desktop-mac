import Foundation

/// How to connect one kind of agent, with the token and the server's address filled in. It holds
/// the token's value, so nothing keeps one longer than the sheet that shows it.
public struct ClientSetup: Sendable, Redacted {
    public struct Step: Sendable, Redacted {
        public let words: String
        /// The page of the docs that says how.
        public var docs: URL?
        /// What to paste.
        public var snippet: String?
    }

    public let steps: [Step]
    public let note: String
    /// Where the address in the steps comes from. Nil when it is not in them.
    public let address: String?

    public enum Client: String, CaseIterable, Sendable {
        case claudeCode, claudeDesktop, codex, gemini, openClaw, muse, other

        public var name: String {
            switch self {
            case .claudeCode: "Claude Code"
            case .claudeDesktop: "Claude Desktop"
            case .codex: "Codex"
            case .gemini: "Gemini"
            case .openClaw: "OpenClaw"
            case .muse: "Meta Muse"
            case .other: "Other"
            }
        }
    }

    private static let givenOut =
        "The address above is the one Purser gives out (PURSER_PUBLIC_URL). If your agent reaches "
        + "Purser at another address, change the host in the snippet."

    private static let museDocs = URL(
        string: "https://mlamoure.github.io/purser/how-to/connect-muse/")!
    /// Stands for the address on the person's Tailscale network when Purser's own is not https.
    private static let exampleAddress = "https://purser.example.ts.net/mcp"

    public init(_ client: Client, url: String, token: OneTimeToken) {
        let bearer = "Bearer \(token.value)"
        let isHTTPS = URLComponents(string: url)?.scheme?.lowercased() == "https"
        address = client == .muse && !isHTTPS ? nil : Self.givenOut
        switch client {
        case .claudeCode:
            steps = [
                Step(
                    words: "Run this in a terminal on the machine where you use Claude Code, then "
                        + "start a new session (claude --continue keeps the conversation):",
                    snippet: "claude mcp add --transport http --scope user purser \(url) "
                        + "--header \"Authorization: \(bearer)\"")
            ]
            note =
                "--scope user makes Purser available in every folder, not only the one the "
                + "command ran in."
        case .claudeDesktop:
            var arguments = ["-y", "mcp-remote", url]
            if Self.needsAllowHTTP(url) { arguments.append("--allow-http") }
            arguments += ["--header", "Authorization:${AUTH_HEADER}"]
            steps = [
                Step(
                    words: "Claude Desktop reaches a server on your own machine or home network "
                        + "through a small bridge program, which needs Node.js. Open Settings, "
                        + "then Developer, then Edit Config, and put this in "
                        + "claude_desktop_config.json (if the file already has mcpServers, add "
                        + "purser beside the others). Then quit and reopen Claude Desktop.",
                    snippet: Self.pretty([
                        "mcpServers": [
                            "purser": [
                                "command": "npx",
                                "args": .array(arguments.map(JSONValue.string)),
                                "env": ["AUTH_HEADER": .string(bearer)],
                            ]
                        ]
                    ]))
            ]
            note =
                "The Connectors dialog in claude.ai and Claude Desktop, and the ChatGPT app, "
                + "connect from the vendor's servers, so they cannot reach a Purser on your own "
                + "machine or home network."
        case .codex:
            steps = [
                Step(
                    words: "Codex (OpenAI's agent: the CLI, desktop app and IDE extension share "
                        + "one config). Add this to ~/.codex/config.toml, then restart Codex or "
                        + "open a new thread:",
                    snippet: "[mcp_servers.purser]\nurl = \"\(url)\"\n"
                        + "http_headers = { Authorization = \"\(bearer)\" }"),
                Step(
                    words: "The file now holds the token, so make it readable only by you:",
                    snippet: "chmod 600 ~/.codex/config.toml"),
            ]
            note =
                "To keep the token out of the file, write bearer_token_env_var = \"PURSER_TOKEN\" "
                + "in place of the http_headers line and set PURSER_TOKEN wherever Codex starts. "
                + "Check with codex mcp list. The ChatGPT app cannot reach a Purser on your own "
                + "machine or home network."
        case .gemini:
            steps = [
                Step(
                    words: "Gemini CLI and Gemini Code Assist share their settings. One command:",
                    snippet: "gemini mcp add --scope user --transport http --header "
                        + "\"Authorization: \(bearer)\" purser \(url)")
            ]
            note =
                "--scope user makes Purser available in every folder. Gemini CLI loads MCP "
                + "servers only in folders you have marked as trusted. The consumer Gemini app "
                + "does not support custom MCP servers."
        case .openClaw:
            steps = [
                Step(
                    words: "OpenClaw: one command on the gateway host:",
                    snippet: "openclaw mcp add purser --url \(url) --transport streamable-http "
                        + "--header \"Authorization: \(bearer)\"")
            ]
            note = "Restart the gateway afterwards so the tools are picked up."
        case .muse:
            let message = Step(
                words: "Then send Muse this message:",
                snippet: Self.museMessage(isHTTPS ? url : Self.exampleAddress))
            let replace = Step(
                words: "Replace \(Self.exampleAddress) with the https:// address Tailscale gives "
                    + "Purser, followed by /mcp. Muse cannot use \(url).")
            steps =
                [
                    Step(
                        words: "Meta Muse runs in Meta's cloud and reaches Purser over your own "
                            + "Tailscale network. First put Purser on that network and let Muse "
                            + "join it.",
                        docs: Self.museDocs), message,
                ] + (isHTTPS ? [] : [replace])
            note =
                "Muse asks for the token in a prompt of its own. Paste it there, never into the "
                + "chat."
        case .other:
            steps = [
                Step(
                    words: "Any MCP client that speaks streamable HTTP. The usual config shape:",
                    snippet: Self.pretty([
                        "mcpServers": [
                            "purser": [
                                "type": "http", "url": .string(url),
                                "headers": ["Authorization": .string(bearer)],
                            ]
                        ]
                    ]))
            ]
            note = "A client that only speaks stdio can use the bridge shown under Claude Desktop."
        }
    }

    /// A chat message, which has Muse build its own connector. It never holds the token: Muse asks
    /// for that outside the chat.
    private static func museMessage(_ url: String) -> String {
        "Connect to my Purser, the self-hosted personal finance app I run at home. It is on my "
            + "tailnet and offers an MCP server over streamable HTTP at \(url), signed in with an "
            + "API token sent as an Authorization: Bearer header. Build a custom connector for it. "
            + "Ask me for the token through your secure credential prompt, not in this chat. Then "
            + "call its describe tool, tell me which accounts you can see, and save the connection "
            + "so you can use it in future conversations."
    }

    /// The bridge refuses plain HTTP to another machine unless it is told.
    static func needsAllowHTTP(_ url: String) -> Bool {
        guard let parts = URLComponents(string: url), parts.scheme == "http" else { return false }
        let host = parts.host?.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return !["localhost", "127.0.0.1", "::1"].contains(host)
    }

    private static func pretty(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
