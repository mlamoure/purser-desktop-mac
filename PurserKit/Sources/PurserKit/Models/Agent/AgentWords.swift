import Foundation

/// What the agent's popover, pane and cards say, in the web's words.
public enum AgentWords {
    /// The name set in Settings, else "Agent".
    public static func name(_ custom: String) -> String {
        let name = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Agent" : name
    }

    /// Before an agent has ever connected.
    public static let connect = "Connect your AI agent"
    public static let askAdministrator = "Ask a Purser admin to create a token for your agent."
    public static let waits = "Not connected. This waits in the queue."

    static func newAnswers(_ count: Int) -> String {
        "\(count) new \(count == 1 ? "answer" : "answers")"
    }

    static func days(_ count: Int) -> String { "\(count) \(count == 1 ? "day" : "days")" }
    static func rows(_ count: Int) -> String { "\(count) \(count == 1 ? "row" : "rows")" }

    // MARK: Asking

    public static func title(_ mode: AgentMode, _ name: String) -> String {
        mode == .question ? "Ask \(name)" : "Have \(name) change something"
    }

    public static func explanation(_ mode: AgentMode, _ name: String) -> String {
        switch mode {
        case .question:
            "\(name) is asked to answer only and change nothing. The answer opens in its pane."
        case .change:
            "\(name) may change what its access allows. Each row lights up on this page as it "
                + "changes."
        }
    }

    public static func send(_ mode: AgentMode, _ name: String) -> String {
        mode == .question ? "Ask" : "Send to \(name)"
    }

    /// Under a message: what kind it was.
    public static func kind(_ mode: AgentMode?) -> String {
        mode == .change ? "Change request" : "Ask"
    }

    // MARK: Requests

    public static func closed(_ status: AgentRequestStatus) -> String? {
        switch status {
        case .expired: "This request expired."
        case .cleared: "This request was cleared."
        default: nil
        }
    }

    public static func changed(_ count: Int?) -> String? {
        count.map { $0 == 0 ? "made no changes" : "changed \(rows($0))" }
    }

    public static func working(changed count: Int?) -> String? {
        count.map { "\(rows($0)) changed so far" }
    }

    public static func done(changed count: Int) -> String { "Request done · \(count) changed" }

    public static func couldNot(_ name: String) -> String { "\(name) could not finish this." }

    static func firstLine(_ text: String?) -> String {
        (text ?? "").split { $0.isNewline }.first.map(String.init) ?? ""
    }

    // MARK: The queue

    public static func queued(_ count: Int) -> String { "\(count) queued" }

    public static func queueExplained(expireDays: Int) -> String {
        "Handed to it the next time it connects. Unanswered items expire after "
            + "\(days(expireDays))."
    }

    public static func clearQuestion(_ count: Int) -> String {
        "Clear \(count) \(count == 1 ? "item" : "items")?"
    }

    // MARK: Connecting

    /// Where the agent listens, and what to tell it.
    public static func instructions(publicURL: String) -> (socket: String, text: String) {
        var socket = "/agent-ui/socket"
        if var address = URLComponents(string: publicURL), address.host != nil {
            address.scheme = address.scheme == "http" ? "ws" : "wss"
            address.path = "/agent-ui/socket"
            address.query = nil
            address.fragment = nil
            socket = address.string ?? socket
        }
        let text =
            "Connect to the Purser UI at \(socket) with your Purser token, or check for agent "
            + "requests with the list_agent_requests tool. Answer each question or change request "
            + "that arrives, reading and changing data only through Purser’s MCP tools. Follow the "
            + "purser-ui skill."
        return (socket, text)
    }

    // MARK: What changed

    /// `account_id` is "Account id".
    static func field(_ code: String) -> String { Values.plainWords(code) }

    static func undo(_ tool: String) -> String {
        let how =
            switch tool {
            case "update_transaction": "edit the transaction back to its previous values."
            case "void_transaction": "void or restore the transaction from its row."
            case "unsplit_transaction": "open the split and unsplit the transaction."
            case "reverse_value_change": "reverse the value change from its row."
            case "reverse_position_event": "reverse the position event from the holding."
            case "save_budget": "restore the previous targets from the budget."
            default: "use \(tool)."
            }
        return "To undo, \(how)"
    }
}

extension AgentSummary {
    /// The agent's name and state in one line: "Ledger working, 2 new answers".
    public var words: String {
        if agent.presence == .never { return AgentWords.connect }
        let state =
            if working > 0 {
                "working"
            } else if unseen > 0 {
                AgentWords.newAnswers(unseen)
            } else if agent.presence == .disconnected {
                "not connected"
            } else {
                "connected"
            }
        let more = working > 0 && unseen > 0 ? ", \(AgentWords.newAnswers(unseen))" : ""
        return "\(agent.name) \(state)\(more)"
    }
}

extension AgentSummary.Agent {
    /// Under the name at the head of the pane.
    public func presenceWords(_ values: Values, now: Date) -> String {
        switch presence {
        case .connected:
            tokenName.map { "Connected · token “\($0)”" } ?? "Connected"
        default:
            lastHeardAt.map { "Last heard from \(values.relative($0, now: now))" }
                ?? "Not connected"
        }
    }

    /// What asking does while the agent is away.
    public func awayWords(expireDays: Int, _ values: Values, now: Date) -> String {
        var words = ""
        if let lastHeardAt {
            words = "Last heard from \(values.relative(lastHeardAt, now: now))"
            if let tokenName { words += ", with the token \(tokenName)" }
            words += ". "
        }
        return words
            + "What you ask now waits in the queue and goes to your agent when it next connects. "
            + "Unanswered items expire after \(AgentWords.days(expireDays))."
    }
}

// MARK: Values an agent or the record wrote

extension Values {
    /// A label the server made, with its day and amount as the app writes them: "Spotify · -11.99
    /// · 2026-12-24" is "Spotify · -$11.99 · Dec 24, 2026". The label does not say the currency.
    func agentLabel(_ label: String, currency: String? = nil) -> String {
        label.components(separatedBy: " · ").map { part in
            if let day = LedgerDay(part) { return self.day(day) }
            if let amount = Self.writtenAmount(part) { return self.amount(amount, currency) }
            let lot = part.components(separatedBy: " lot of ")
            if lot.count == 2, let day = LedgerDay(lot[1]) {
                return "\(lot[0]) lot of \(self.day(day))"
            }
            return part
        }.joined(separator: " · ")
    }

    /// A value of Purser's record. `field` tells an amount from a quantity.
    func recorded(_ value: JSONValue?, field: String, currency: String?) -> String {
        switch value {
        case nil, .null, .string(""): return Self.missing
        case .string(let text):
            if let day = LedgerDay(text) { return self.day(day) }
            if field.contains("amount") || field.contains("balance"),
                let amount = Self.writtenAmount(text)
            {
                return self.amount(amount, currency)
            }
            if let moment = try? Timestamps().decode(text) { return time(moment) }
            return text
        case .bool(let isOn): return isOn ? "Yes" : "No"
        case .number(let number): return number.formatted(.number.locale(locale))
        case .array(let items):
            if items.isEmpty { return "None" }
            return items.map { recorded($0, field: field, currency: currency) }
                .joined(separator: ", ")
        case .object(let members):
            return members.sorted { $0.key < $1.key }.map { name, value in
                let written = recorded(value, field: name, currency: currency)
                return "\(AgentWords.field(name)) \(written)"
            }.joined(separator: "; ")
        }
    }

    private func amount(_ amount: Money, _ currency: String?) -> String {
        if let currency { return money(amount, currency: currency) }
        return amount.rounded(to: 2).decimal
            .formatted(.number.locale(locale).precision(.fractionLength(2)))
    }

    /// An amount as the server writes one, with its cents: a year or a count is none.
    private static func writtenAmount(_ text: String) -> Money? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let whole = parts[0].hasPrefix("-") ? parts[0].dropFirst() : parts[0]
        guard parts.count == 2, parts[1].count >= 2, !whole.isEmpty,
            (whole + parts[1]).allSatisfy({ $0.isASCII && $0.isNumber })
        else { return nil }
        return Money(text)
    }
}
