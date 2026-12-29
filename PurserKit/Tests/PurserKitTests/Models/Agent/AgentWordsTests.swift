import Foundation
import Testing

@testable import PurserKit

@Suite struct AgentWordsTests {
    private let values = Values(
        locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!)
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    private func summary(
        _ presence: AgentSummary.Presence, queued: Int = 0, working: Int = 0, unseen: Int = 0
    ) -> AgentSummary {
        AgentSummary(
            queued: queued, working: working, unseen: unseen,
            agent: .init(
                presence: presence, name: "Ledger", lastHeardAt: now.addingTimeInterval(-600),
                tokenName: "Home agent"))
    }

    @Test func theNameAndStateSayEveryState() {
        #expect(summary(.never).words == "Connect your AI agent")
        #expect(summary(.connected).words == "Ledger connected")
        #expect(
            summary(.connected, working: 1, unseen: 2).words == "Ledger working, 2 new answers")
        #expect(summary(.disconnected, queued: 3, unseen: 1).words == "Ledger 1 new answer")
        #expect(summary(.disconnected, queued: 3).words == "Ledger not connected")
        #expect(AgentWords.name("  ") == "Agent")
    }

    @Test func thePaneSaysWhenItWasLastHeardFrom() {
        let agent = summary(.connected).agent
        #expect(agent.presenceWords(values, now: now) == "Connected · token “Home agent”")
        let away = summary(.disconnected).agent
        #expect(away.presenceWords(values, now: now) == "Last heard from 10 minutes ago")
        let words = away.awayWords(expireDays: 7, values, now: now)
        #expect(words.hasPrefix("Last heard from 10 minutes ago, with the token Home agent. What"))
        #expect(words.hasSuffix("Unanswered items expire after 7 days."))
        let unknown = AgentSummary.Agent(
            presence: .disconnected, name: "", lastHeardAt: nil, tokenName: nil)
        #expect(unknown.presenceWords(values, now: now) == "Not connected")
        #expect(unknown.awayWords(expireDays: 1, values, now: now).hasPrefix("What you ask now"))
    }

    @Test func theQueueAndTheAnswersCount() {
        #expect(AgentWords.queued(2) == "2 queued")
        #expect(AgentWords.queueExplained(expireDays: 1).hasSuffix("expire after 1 day."))
        #expect(AgentWords.clearQuestion(1) == "Clear 1 item?")
        #expect(AgentWords.changed(0) == "made no changes")
        #expect(AgentWords.changed(1) == "changed 1 row")
        #expect(AgentWords.changed(nil) == nil)
        #expect(AgentWords.working(changed: 2) == "2 rows changed so far")
    }

    @Test func theInstructionsNameTheSocket() {
        let (socket, text) = AgentWords.instructions(publicURL: "https://purser.example.com:8443")
        #expect(socket == "wss://purser.example.com:8443/agent-ui/socket")
        #expect(text.contains(socket))
        #expect(
            AgentWords.instructions(publicURL: "http://purser.example.com/x?y=1").socket
                == "ws://purser.example.com/agent-ui/socket")
    }

    @Test func labelsWriteTheirValuesAsTheAppDoes() {
        #expect(
            values.agentLabel("Spotify · -11.99 · 2026-12-24", currency: "USD")
                == "Spotify · -$11.99 · Dec 24, 2026")
        // The label does not say which currency.
        #expect(values.agentLabel("Spotify · -1100.5000") == "Spotify · -1,100.50")
        let written = "Transaction · Spotify · −$11.99 · Dec 24, 2026"
        #expect(values.agentLabel(written) == written)
        #expect(values.agentLabel("EXCO lot of 2025-03-01") == "EXCO lot of Mar 1, 2025")
        #expect(
            values.agentLabel("Budget line · Groceries · 2026") == "Budget line · Groceries · 2026")
    }

    @Test func recordedValuesAreWords() {
        func written(_ value: JSONValue?, _ field: String = "payee") -> String {
            values.recorded(value, field: field, currency: "USD")
        }
        #expect(written("2026-12-01", "date") == "Dec 1, 2026")
        #expect(written("-42.1000", "amount") == "-$42.10")
        #expect(written("-42.1000", "quantity") == "-42.1000")
        #expect(written(nil) == "—" && written(.null) == "—" && written("") == "—")
        #expect(written(true) == "Yes" && written([]) == "None")
        #expect(written(["a", "b"]) == "a, b")
        #expect(written(["amount": "5.00", "to_account": "x"]) == "Amount $5.00; To account x")
    }

    @Test func undoSaysHow() {
        #expect(
            AgentWords.undo("update_transaction")
                == "To undo, edit the transaction back to its previous values.")
        #expect(AgentWords.undo("delete_rule") == "To undo, use delete_rule.")
    }
}

@Suite struct AgentTextTests {
    @Test func answersHaveTheSubsetAndNothingElse() {
        let text = AgentText(
            """
            About **Northwind** and *November*:

            - one `code`
            - two [link](https://example.com)

            1. first
            2. second

            ```
            raw <b>html</b>
            ```
            <script>x</script>
            """)
        #expect(text.blocks.count == 5)
        guard case .paragraph(let spans) = text.blocks[0],
            case .list(false, let bullets) = text.blocks[1],
            case .list(true, let numbers) = text.blocks[2]
        else {
            Issue.record("\(text.blocks)")
            return
        }
        #expect(spans.contains { $0.isStrong && $0.text == "Northwind" })
        #expect(spans.contains { $0.isEmphasized && $0.text == "November" })
        #expect(bullets[0].contains { $0.isCode && $0.text == "code" })
        // A link keeps its words, never its address.
        #expect(AgentText.plain(bullets[1]) == "two link")
        #expect(numbers.count == 2)
        #expect(text.blocks[3] == .code("raw <b>html</b>"))
        #expect(text.blocks[4] == .paragraph([.init(text: "<script>x</script>")]))
        #expect(text.plain.contains("• one code\n• two link\n\n"))
        #expect(text.plain.contains("1. first\n2. second"))
    }

    @Test(arguments: [
        ("You spent $412.38. Nothing looks unusual.", "You spent $412.38. Nothing looks unusual."),
        ("# Heading\nand more", "Heading and more"),
        ("![a chart](https://example.com/x.png) shows", "a chart shows"),
        ("the account_id_field and 2 * 3", "the account_id_field and 2 * 3"),
        (#"not \*bold\*"#, "not *bold*"),
        ("a ** b", "a ** b"),
        ("[not a link] and `open", "[not a link] and `open"),
        ("- one\n  goes on\n- two", "• one goes on\n• two"),
        ("```\nnever closed", "never closed"),
        ("", ""),
    ])
    func textStaysText(written: String, plain: String) {
        #expect(AgentText(written).plain == plain)
    }
}
