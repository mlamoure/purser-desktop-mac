import Foundation
import Testing

@testable import PurserKit

/// The first pane of the Settings window: what it lists, how each section stands, and the search.
@MainActor @Suite struct SettingsOverviewTests {
    private nonisolated static let now = Date(timeIntervalSince1970: 1_798_400_000)

    private nonisolated static func ago(_ seconds: TimeInterval) -> JSONValue {
        .string(Timestamps().encode(now.addingTimeInterval(-seconds)))
    }

    /// The pane's model over a server that answers `answers` in place of its own.
    private func overview(
        _ person: SyntheticSettings.Person = .administrator,
        answers: [String: SyntheticBackend.Handler] = [:],
        _ work: @MainActor (SettingsOverviewModel, SentRequests) async throws -> Void
    ) async throws {
        try await withMac { mac in
            let synthetic = SyntheticBackend(rows: 20)
            if person != .administrator { _ = synthetic.answerSettings(person) }
            let sent = SentRequests()
            for path in Self.paths {
                guard let answer = answers[path] ?? synthetic.handler(of: path) else {
                    Issue.record("\(path) has no answer")
                    continue
                }
                synthetic.answer(path) {
                    sent.add($0)
                    return try answer($0)
                }
            }
            let session = AppSession(connect: mac.launch(), synthetic: synthetic)
            session.start()
            await eventually("signed in") { session.person != nil }
            try await work(try #require(SettingsOverviewModel(session: session)), sent)
        }
    }

    private static let paths = [
        "/connections", "/connections/inventory", "/categorize/status", "/rules",
        "/prices/status", "/tokens", "/config", "/users", "/audit",
    ]

    private func words(_ model: SettingsOverviewModel, _ place: SettingsSection.ID) -> String? {
        model.state(of: place, now: Self.now)?.words
    }

    @Test func everySectionSaysHowItStands() async throws {
        let answers: [String: SyntheticBackend.Handler] = [
            "/categorize/status": { _ in try .synthetic(["configured": true]) },
            "/rules": { _ in
                try .synthetic([["state": "active"], ["state": "active"], ["state": "draft"]])
            },
            "/prices/status": { _ in
                try .synthetic(["symbols": [["stale": true], ["stale": false], ["stale": false]]])
            },
            "/tokens": { _ in
                try .synthetic([
                    ["kind": "api", "last_used_at": Self.ago(7200)],
                    ["kind": "api", "last_used_at": Self.ago(90000)],
                    ["kind": "session", "last_used_at": Self.ago(1)],
                ])
            },
            "/config": { _ in
                try .synthetic([
                    "values": [
                        "timezone": "Europe/Lisbon", "oidc_enabled": true, "session_ttl_days": 30,
                    ]
                ])
            },
            "/users": { _ in try .synthetic([["id": "1"]]) },
            "/audit": { _ in try .synthetic(["items": [["at": Self.ago(7200)]]]) },
        ]
        try await overview(answers: answers) { model, sent in
            await eventually("reads them all") {
                SettingsSection.list(forAdministrator: true)
                    .filter { $0.id != .devices && $0.id != .account }
                    .allSatisfy { words(model, $0.id) != nil }
            }
            let hours = model.values.relative(
                Self.now.addingTimeInterval(-7200), now: Self.now)
            #expect(words(model, .categories) == "AI on")
            #expect(words(model, .rules) == "2 rules · 1 draft to review")
            #expect(words(model, .marketData) == "1 of 3 prices stale")
            #expect(model.state(of: .marketData, now: Self.now)?.tone == .warning)
            #expect(words(model, .agents) == "2 tokens · last used \(hours)")
            #expect(words(model, .general) == "Europe/Lisbon")
            #expect(words(model, .users) == "1 user")
            #expect(words(model, .security) == "Password and single sign-on · 30-day sessions")
            #expect(words(model, .audit) == "Last change \(hours)")
            // The same words as the first line of the Connections pane.
            #expect(model.detail(of: .connections, now: Self.now)?.contains("connection") == true)
            #expect(words(model, .devices) == nil && words(model, .account) == nil)
            #expect(sent.requests("GET", "/audit").first?["kind"] == "change")
            #expect(sent.requests("GET", "/audit").first?["limit"] == "1")
            #expect(sent.requests("GET", "/tokens").first?["include_expired"] == "false")
        }
    }

    @Test func aHouseholdThatHasNothingYetSaysSo() async throws {
        let none: SyntheticBackend.Handler = { _ in try .synthetic([]) }
        let answers: [String: SyntheticBackend.Handler] = [
            "/connections": none, "/connections/inventory": none, "/rules": none, "/tokens": none,
            "/categorize/status": { _ in try .synthetic(["configured": false]) },
            "/prices/status": { _ in try .synthetic(["symbols": []]) },
            "/audit": { _ in try .synthetic(["items": []]) },
            "/config": { _ in
                try .synthetic(["values": ["oidc_enabled": false, "session_ttl_days": 7]])
            },
        ]
        try await overview(answers: answers) { model, _ in
            await eventually("reads them all") {
                [.connections, .categories, .rules, .marketData, .agents, .security, .audit]
                    .allSatisfy { words(model, $0) != nil }
            }
            #expect(words(model, .connections) == "No bank connected")
            #expect(words(model, .categories) == "AI off")
            #expect(words(model, .rules) == "0 rules")
            #expect(words(model, .marketData) == "No symbols to price")
            #expect(words(model, .agents) == "No tokens yet")
            #expect(words(model, .security) == "Password sign-in · 7-day sessions")
            #expect(words(model, .audit) == "No changes yet")
        }
    }

    @Test func aTokenNobodyUsedAndPricesThatAreCurrent() async throws {
        let answers: [String: SyntheticBackend.Handler] = [
            "/tokens": { _ in try .synthetic([["kind": "api", "last_used_at": nil]]) },
            "/prices/status": { _ in try .synthetic(["symbols": [["stale": false]]]) },
        ]
        try await overview(answers: answers) { model, _ in
            await eventually("reads them") {
                words(model, .agents) != nil && words(model, .marketData) != nil
            }
            #expect(words(model, .agents) == "1 token · never used")
            #expect(words(model, .marketData) == "1 symbol, prices current")
            #expect(model.state(of: .marketData, now: Self.now)?.tone == .good)
        }
    }

    @Test func aReadThatFailsLeavesOnlyItsOwnRowWithoutAState() async throws {
        let answers: [String: SyntheticBackend.Handler] = [
            "/rules": { _ in throw PurserError.unreachable("no answer") }
        ]
        try await overview(answers: answers) { model, sent in
            await eventually("reads the others") {
                words(model, .categories) != nil && words(model, .audit) != nil
                    && !sent.requests("GET", "/rules").isEmpty
            }
            #expect(words(model, .rules) == nil)
        }
    }

    @Test func aMemberAsksForNothingThatIsAnAdministrators() async throws {
        try await overview(.member) { model, sent in
            await eventually("reads its own") {
                [.categories, .rules, .marketData, .agents].allSatisfy { words(model, $0) != nil }
            }
            #expect(!model.isAdministrator)
            for path in ["/config", "/users", "/audit"] {
                #expect(sent.requests("GET", path).isEmpty, "\(path)")
            }
        }
    }

    // MARK: What it lists and finds

    private func names(_ text: String = "", administrator: Bool = true) -> [String] {
        SettingsSection.list(matching: text, forAdministrator: administrator).map(\.name)
    }

    @Test func theListHasTheWebsSectionsForThePerson() {
        let member = [
            "Connections", "Categories", "Rules", "Market data", "Agents & API",
            "Signed-in devices", "Your account",
        ]
        #expect(names(administrator: false) == member)
        #expect(names() == member + ["General", "Users", "Security", "Audit log"])
        #expect(names("  ") == names())
    }

    @Test(
        arguments: [
            ("Signed-in devices", "devices", nil), ("Your account", "general", "account"),
            ("Audit log", "security", "audit"), ("audit", "security", "audit"),
            ("Events", "agents", "events"), ("ask me", "agents", "ask-before"),
            ("password", "general", "account"), ("encryption key", "security", "security"),
            ("general", "general", nil), ("time zone", "general", nil),
        ] as [(String, String, String?)])
    func theSearchOpensTheRightPlace(text: String, pane: String, row: String?) {
        let best = SettingsSection.best(
            SettingsSection.list(matching: text, forAdministrator: true), for: text)
        #expect(best?.pane == pane && best?.row == row, "\(best?.name ?? "nothing")")
    }

    @Test func theSearchHidesFromAMemberWhatIsAnAdministrators() {
        #expect(names("audit log", administrator: false).isEmpty)
        #expect(names("ask me before", administrator: false).isEmpty)
        #expect(names("no such setting").isEmpty)
        #expect(SettingsSection.best([], for: "x") == nil)
        #expect(SettingsSection.best(SettingsSection.all, for: " ") == nil)
    }
}
