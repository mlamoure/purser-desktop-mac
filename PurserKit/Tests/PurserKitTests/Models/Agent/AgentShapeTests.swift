import Foundation
import PurserAPI
import Testing

@testable import PurserKit

@Suite struct AgentShapeTests {
    private func read<T: Decodable>(_ value: JSONValue, as type: T.Type) throws -> T {
        try Coding.decoder.decode(type, from: Coding.encoder.encode(value))
    }

    /// As the server's API describes them, today's and a later release's.
    @Test(arguments: [ServerSchema.Fill.full, .sparse, .newer])
    func theServersAnswersDecode(fill: ServerSchema.Fill) throws {
        let schema = try ServerSchema()
        func read<T: Decodable>(_ path: String, _ type: T.Type) throws {
            _ = try Coding.decoder.decode(type, from: schema.answer(path, fill))
        }
        try read("/agent-requests/summary", AgentSummary.self)
        try read("/config/agent-ui", AgentSettings.self)
        try read("/agent-requests", [AgentThreadItem].self)
        try read("/agent-requests/{id}", AgentThread.self)
        try read("/agent-requests/{id}/changes", AgentChanges.self)
        try read("/agent-requests/questions", AgentQuestions.self)
    }

    @Test func aThreadKnowsItsAnswerAndItsFollowUp() throws {
        let moment: JSONValue = "2026-12-13T10:00:00+00:00"
        func entry(_ id: String, _ seq: Int, _ kind: String) -> JSONValue {
            [
                "id": .string(id), "seq": .number(Decimal(seq)), "at": moment,
                "kind": .string(kind), "author_name": nil, "text": "Rename it", "refs": [],
                "suggested_change": nil, "mode": "change", "outcome": nil,
            ]
        }
        let thread: JSONValue = [
            "id": "r", "mode": "question", "status": "answered", "claimed_at": nil, "seen_at": nil,
            "anchors": [
                [
                    "kind": "transaction", "transaction_id": "t", "account_id": nil,
                    "label": "Transaction · Contoso", "filters": nil,
                ]
            ],
            "entries": [entry("e1", 1, "question"), entry("e2", 2, "answer")],
        ]
        let read = try read(thread, as: AgentThread.self)
        #expect(read.unseenAnswer?.id == "e2")
        #expect(read.followUpMode == .change)
        #expect(read.items[0].label == "Transaction · Contoso")
        // Sent again, without the nulls the server would refuse.
        #expect(
            read.items[0].sent == [
                "kind": "transaction", "transaction_id": "t", "label": "Transaction · Contoso",
            ])
        let seen = try self.read(thread.with(["seen_at": moment]), as: AgentThread.self)
        #expect(seen.unseenAnswer == nil)
        let working = try self.read(
            thread.with(["status": "claimed", "claimed_at": "2026-12-13T10:00:05Z"]),
            as: AgentThread.self)
        #expect(working.pickedUpAt != nil)
    }

    @Test func changesCountWhatWasReportedElseWhatWasRecorded() throws {
        let record: JSONValue = [
            "audit_id": "a", "seq": 3, "at": "2026-12-13T10:00:30+00:00",
            "entity_type": "transaction", "entity_id": "t", "action": "transaction.update",
            "before": ["payee": "Contoso", "memo": nil],
            "after": ["payee": "Contoso Coffee", "memo": nil], "undo": nil,
        ]
        let body: JSONValue = [
            "reported": [], "record": [record], "unreported": [["kind": "transaction", "id": "t"]],
            "overlap": true, "answer_record_counts": ["e2": 1], "active_record_count": 0,
        ]
        let changes = try read(body, as: AgentChanges.self)
        #expect(changes.count(ofAnswer: "e2") == 1 && changes.count(ofAnswer: "e9") == 0)
        #expect(changes.total == 1)
        let values = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)
        let words = AgentRecord(changes, name: "Ledger", values: values)
        #expect(words.total == "Thread total · changed 1")
        #expect(words.overlap?.hasPrefix("Ledger worked on other requests") == true)
        let change = try #require(words.changes.first)
        #expect(change.title == "Transaction · update" && change.isUnreported)
        #expect(change.fields.map(\.name) == ["Payee"])
        #expect(change.fields[0].before == "Contoso" && change.fields[0].after == "Contoso Coffee")
        #expect(change.undo == nil && change.transaction?.id == "t")
    }

    @Test func questionsGoByKindAndVariant() throws {
        func set(_ text: String) -> JSONValue { ["question": [.string(text)]] }
        let questions = try read(
            [
                "chart": set("chart"), "chart.spending": set("spending"), "lot": set("lot"),
                "lot.not_in_a_lot": set("loose"), "many": set("many"),
                "holding": ["question": [], "change": ["Record a sale."]],
            ], as: AgentQuestions.self)
        func ask(_ mode: AgentMode, _ anchors: JSONValue...) -> [String] {
            questions.suggestions(mode, for: anchors.map(AgentAnchor.init(server:)))
        }
        #expect(ask(.question, ["kind": "chart", "chart": "spending"]) == ["spending"])
        #expect(ask(.question, ["kind": "chart", "chart": "forecast"]) == ["chart"])
        #expect(ask(.question, ["kind": "lot", "lot_id": "l"]) == ["lot"])
        #expect(ask(.question, ["kind": "lot", "symbol": "EXCO"]) == ["loose"])
        #expect(ask(.question, ["kind": "lot"], ["kind": "chart"]) == ["many"])
        #expect(ask(.change, ["kind": "holding"]) == ["Record a sale."])
        #expect(ask(.change, ["kind": "chart"]).isEmpty)
        #expect(ask(.question, ["kind": "transaction"]).isEmpty && ask(.question).isEmpty)
    }

    @Test func pagesHaveTheWebsPaths() {
        let routes =
            Route.pages + [
                .account("a-1", transaction: nil), .holding(account: "a-1", symbol: "BRK/B é"),
            ]
        for route in routes { #expect(Route(webPath: route.webPath) == route) }
        #expect(Route.bills.webPath == "/schedules")
        for path in ["", "//example.com", "/accounts/", "/accounts/..", "/settings", "/a/b/c/d/e"] {
            #expect(Route(webPath: path) == nil, "\(path)")
        }
        #expect(
            AgentAnchor.page(.overview, title: "Overview").sent
                == ["kind": "page", "route": "/", "title": "Overview"])
        // The server takes no query in it.
        #expect(
            AgentAnchor.page(.editSchedule("s"), title: "Bills").sent["route"] == "/schedules")
    }

    @Test(
        arguments: [
            ("\"/agent-ui/icon.svg?v=rocket_launch\"", "rocket_launch"), ("null", nil),
            ("\"/agent-ui/icon.svg\"", nil),
        ] as [(String, String?)])
    func theIconsNameIsInItsAddress(address: String, name: String?) throws {
        let json = """
            {"state":"connected","name":"Helper","icon_url":\(address),"last_heard_at":null,
            "token_name":null}
            """
        let agent = try JSONDecoder().decode(AgentSummary.Agent.self, from: Data(json.utf8))
        #expect(agent.icon == name)
    }
}
