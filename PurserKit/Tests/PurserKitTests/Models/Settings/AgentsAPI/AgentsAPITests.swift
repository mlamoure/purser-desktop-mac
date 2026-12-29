import Foundation
import Synchronization
import Testing

@testable import PurserKit

private let now = Date(timeIntervalSince1970: 1_798_113_600)  // 2026-12-24T12:00:00Z

@Suite struct ReceiverRequestTests {
    /// Its end is where the real domain is, so no question may leave it out.
    @Test func allowingNamesTheWholeAddressAndTheToken() throws {
        let origin =
            "https://agent-gateway.example.com.\(String(repeating: "a", count: 63)).example.net"
        let request = try Coding.decoder.decode(
            ReceiverRequest.self,
            from: Coding.encoder.encode(
                [
                    "id": "1", "origin": .string(origin), "token_name": "ledger-helper",
                    "status": "pending", "asks": 1, "first_asked_at": "2026-12-26T10:00:00Z",
                ] as JSONValue))
        #expect(request.allowDetail.hasPrefix("\(origin)\n"))
        #expect(request.allowDetail.contains("“ledger-helper”"))
    }
}

@Suite struct TokenWordsTests {
    @Test func expiryIsAChoiceOfDaysOrNever() {
        #expect(TokenExpiry.never.date(from: now) == nil)
        #expect(TokenExpiry.month.date(from: now)?.ISO8601Format() == "2027-01-23T12:00:00Z")
        #expect(TokenExpiry.year.date(from: now)?.ISO8601Format() == "2027-12-24T12:00:00Z")
    }

    @Test func aNewTokenSaysWhatItWaitsFor() {
        var new = NewToken()
        #expect(new.hint == "Enter a token name.")
        new.name = "  my-agent "
        #expect(new.hint == nil)
        #expect(new.body(at: now) == ["name": "my-agent", "scopes": ["read", "write"]])
        new.scopes = []
        #expect(new.hint == "Choose at least one scope.")
    }

    @Test func eachClientGetsItsSetupWithTheTokenAndAddress() {
        let url = "https://purser.example.com/mcp"
        let token = OneTimeToken(value: "tok_synthetic")
        for client in ClientSetup.Client.allCases {
            let setup = ClientSetup(client, url: url, token: token)
            let snippets = setup.steps.compactMap(\.snippet).joined()
            #expect(snippets.contains("tok_synthetic") == (client != .muse), "\(client)")
            #expect(snippets.contains(url) && setup.address != nil, "\(client)")
        }
        #expect(
            ClientSetup(.claudeCode, url: url, token: token).steps[0].snippet?.hasPrefix(
                "claude mcp add --transport http --scope user purser https://") == true)
        let home = "http://192.0.2.4:8000/mcp"
        #expect(
            ClientSetup(.claudeDesktop, url: home, token: token).steps[0].snippet?
                .contains("--allow-http") == true)
        #expect(!ClientSetup.needsAllowHTTP("http://localhost:8000/mcp"))
    }

    /// The web's words, in its order.
    @Test func museGetsAMessageWithTheAddressAndNeverTheToken() {
        #expect(
            ClientSetup.Client.allCases.map(\.name).suffix(3) == ["OpenClaw", "Meta Muse", "Other"])
        let token = OneTimeToken(value: "tok_synthetic")
        let url = "https://purser.tailnet.example/mcp"
        let setup = ClientSetup(.muse, url: url, token: token)
        #expect(
            setup.steps.map(\.words) == [
                "Meta Muse runs in Meta's cloud and reaches Purser over your own Tailscale network. "
                    + "First put Purser on that network and let Muse join it.",
                "Then send Muse this message:",
            ])
        #expect(
            setup.steps.map(\.docs?.absoluteString) == [
                "https://mlamoure.github.io/purser/how-to/connect-muse/", nil,
            ])
        #expect(
            setup.steps.map(\.snippet) == [
                nil,
                "Connect to my Purser, the self-hosted personal finance app I run at home. It is on "
                    + "my tailnet and offers an MCP server over streamable HTTP at \(url), signed in "
                    + "with an API token sent as an Authorization: Bearer header. Build a custom "
                    + "connector for it. Ask me for the token through your secure credential prompt, "
                    + "not in this chat. Then call its describe tool, tell me which accounts you can "
                    + "see, and save the connection so you can use it in future conversations.",
            ])
        #expect(
            setup.note
                == "Muse asks for the token in a prompt of its own. Paste it there, never into the chat."
        )
        #expect(setup.address?.contains("PURSER_PUBLIC_URL") == true)
    }

    /// Muse cannot use an address without HTTPS, so its message has an example to replace.
    @Test func museNeedsAnAddressWithHTTPS() {
        let home = "http://192.0.2.4:8000/mcp"
        let example = "https://purser.example.ts.net/mcp"
        let token = OneTimeToken(value: "tok_synthetic")
        let setup = ClientSetup(.muse, url: home, token: token)
        let message = setup.steps[1].snippet ?? ""
        #expect(message.contains("streamable HTTP at \(example), signed in"))
        #expect(!message.contains(home) && !message.contains(token.value))
        #expect(
            setup.steps.last?.words
                == "Replace \(example) with the https:// address Tailscale gives Purser, followed by "
                + "/mcp. Muse cannot use \(home).")
        #expect(setup.steps.count == 3 && setup.address == nil)
        #expect(ClientSetup(.muse, url: "HTTPS://a.example/mcp", token: token).steps.count == 2)
    }
}

@Suite struct EventModelTests {
    private func hook(_ changes: [String: JSONValue] = [:]) throws -> Webhook {
        let base: JSONValue = [
            "id": "demo", "url": "https://one.example.com/old", "event_types": ["*"],
            "active": true, "has_secret": true, "has_auth_header": true,
            "auth_header_name": "Authorization",
        ]
        return try Coding.decoder.decode(
            Webhook.self, from: Coding.encoder.encode(base.with(changes)))
    }

    @Test func originChangesCannotCarryACredential() throws {
        var draft = WebhookDraft(editing: try hook())
        draft.url = "https://one.example.com:443/new"
        let body = try draft.body()
        for key in ["kind", "auth_header", "secret"] { #expect(body[key] == nil) }
        draft.url = "https://two.example.com/"
        #expect(draft.isBlocked && draft.movedWarning != nil)
        #expect(throws: SettingsProblem.self) { try draft.body() }
        draft.removesHeader = true
        #expect(try draft.body()["auth_header"] == .null)

        var claw = WebhookDraft(editing: try hook(["kind": "openclaw"]))
        claw.events = ["bill.late"]
        claw.url = "https://two.example.com/"
        #expect(throws: SettingsProblem.self) { try claw.body() }
        claw.token = "synthetic-hook-token"
        #expect(try claw.body()["openclaw"]?["token"] == "synthetic-hook-token")
    }

    @Test func aMovedReceiverWaitsForItsCredentialAgain() throws {
        var draft = WebhookDraft(editing: try hook())
        draft.url = "https://two.example.com/a"
        #expect(draft.isBlocked)
        draft.headerValue = "Bearer x"
        #expect(!draft.isBlocked)
        func words(_ answer: JSONValue) throws -> String {
            try Coding.decoder.decode(WebhookTest.self, from: Coding.encoder.encode(answer)).words
        }
        #expect(
            try words(["delivered": true, "response_status": 204])
                == "Test sent: the receiver answered 204.")
        #expect(
            try words(["delivered": false, "error": "timeout"])
                == "Test not delivered: timeout.")
    }

    @Test func whatTheServerCannotReadIsEnteredAgain() throws {
        var draft = WebhookDraft(editing: try hook(["unreadable": ["filters"]]))
        #expect(draft.unreadable?.contains("stored filters") == true && draft.isBlocked)
        draft.enteredAgain = true
        #expect(!draft.isBlocked)
    }

    @Test func originsAreDistinctHTTPSOrigins() throws {
        #expect(
            try Receiver.origins(
                "https://a.example.com, https://a.example.com:443\nhttps://b.example.com:555")
                == ["https://a.example.com", "https://b.example.com:555"])
        for invalid in [
            "http://a.example.com", "https://a.example.com/callback",
            "https://user@a.example.com", "https://a.example.com?key=1",
        ] {
            #expect(throws: SettingsProblem.self, "\(invalid)") {
                try Receiver.origins(invalid)
            }
        }
    }

    @Test func openClawSaysEachEventStartsAChargedTurn() throws {
        let types = try Coding.decoder.decode(
            [EventType].self,
            from: Coding.encoder.encode(
                [
                    ["type": "bill.late", "last_30_days": 3, "has_facts": true],
                    ["type": "budget.threshold", "last_30_days": 1, "has_facts": true],
                ] as JSONValue))
        var draft = WebhookDraft(new: .openClaw)
        #expect(draft.charge(types).hasPrefix("Choose the events"))
        draft.events = ["bill.late"]
        #expect(draft.charge(types).hasPrefix("These events fired 3 times"))
    }

    @Test func integrationChangesPatchOnlyEditedFields() throws {
        let current = try Coding.decoder.decode(
            AgentIntegration.self,
            from: Data(
                #"{"agent_ui_enabled":true,"agent_ui_name":"Agent","agent_ui_expire_days":7}"#
                    .utf8))
        #expect(try current.body(.name(" Agent ")) == nil)
        #expect(try current.body(.icon(nil)) == nil)
        #expect(try current.body(.expireDays("90")) == ["agent_ui_expire_days": 90])
        for change in [
            AgentIntegration.Change.expireDays("91"), .icon("Smart Toy"),
            .name(String(repeating: "x", count: 41)),
        ] {
            #expect(throws: SettingsProblem.self) { try current.body(change) }
        }
    }
}

@MainActor @Suite struct AgentsAPIFlowTests {
    @Test func aTokenIsCreatedShownOnceAndRevoked() async throws {
        try await withSettings { app in
            let model = TokensModel(session: app.session)
            model.start()
            await eventually("reads them") { model.tokens != nil }
            #expect(model.tokens?.contains { $0.name == "old-import" } == false)
            #expect(model.tokens?.contains { $0.name.hasPrefix("session:") } == false)
            var new = NewToken()
            new.name = "my-agent"
            #expect(!(try await model.create(new)).value.isEmpty)
            await eventually("lists it") {
                model.tokens?.contains { $0.name == "my-agent" } == true
            }
            let token = try #require(model.tokens?.first { $0.name == "my-agent" })
            try await model.revoke(token)
            await eventually("gone") { model.tokens?.contains { $0.id == token.id } == false }
            model.showExpired(true)
            await eventually("still there, as one that ended") {
                model.tokens?.first { $0.id == token.id }?.isExpired(at: Date()) == true
            }
        }
    }

    /// The next person at this Mac sees neither the token nor what went wrong.
    @Test(arguments: [true, false])
    func aTokenThatArrivesAfterSigningOutIsDropped(_ isAnswered: Bool) async throws {
        try await withMac { mac in
            let asked = Mutex(false)
            let signedOut = DispatchSemaphore(value: 0)
            let backend = SyntheticBackend(rows: 20)
            _ = backend.answerSettings(.administrator)
            backend.answer("/tokens") { request in
                guard request.method == "POST" else { return .synthetic(Data("[]".utf8)) }
                asked.withLock { $0 = true }
                _ = signedOut.wait(timeout: .now() + 10)
                guard isAnswered else { throw PurserError.unreachable("") }
                return .synthetic(Data(#"{"token":"purser-example"}"#.utf8), status: 201)
            }
            let session = AppSession(connect: mac.launch(), synthetic: backend)
            session.start()
            let model = TokensModel(session: session)
            var new = NewToken()
            new.name = "agent"
            let creating = Task { [new] in _ = try await model.create(new) }
            await eventually("asked") { asked.withLock { $0 } }
            session.end()
            signedOut.signal()
            await #expect(throws: CancellationError.self) { try await creating.value }
        }
    }

    @Test func aReceiverIsAllowedAndASubscriptionEnds() async throws {
        try await withSettings { app in
            let model = EventsModel(session: app.session)
            let settings = ServerSettingsModel(session: app.session)
            model.start()
            settings.start()
            await eventually("reads them") {
                model.waiting.count == 2 && model.subscriptions?.count == 2
                    && model.webhooks?.count == 3
            }
            #expect(model.dismissed.count == 1)
            let origin = "https://agent-gateway.example.com"
            try await model.allow(try #require(model.waiting.first { $0.origin == origin }))
            await eventually("is allowed") {
                model.waiting.count == 1 && settings.settings?.callbackOrigins == [origin]
            }
            let first = try #require(model.subscriptions?.first)
            try await model.end(first)
            await eventually("has ended") { model.subscriptions?.count == 1 }
        }
    }

    @Test func aWebhookIsAddedTurnedOffAndOnAgain() async throws {
        try await withSettings { app in
            let model = EventsModel(session: app.session)
            model.start()
            await eventually("reads them") { model.webhooks?.count == 3 }
            var draft = WebhookDraft(new: .generic)
            draft.url = "https://new.example.com/hook"
            draft.secret = "synthetic-secret"
            try await model.save(draft)
            @MainActor func added() -> Webhook? {
                model.webhooks?.first { $0.url == "https://new.example.com/hook" }
            }
            await eventually("lists it") { added()?.hasSecret == true }
            let webhook = try #require(added())
            try await model.turn(webhook, on: false)
            await eventually("is off") { added()?.isOn == false }
            try await model.turn(webhook, on: true)
            await eventually("is on") { added()?.isOn == true }
        }
    }

    /// A one-time token, a password and a webhook's secrets reach no log, no default and no
    /// error, whether the server takes them or not.
    @Test func noSecretIsLoggedStoredOrRepeated() async throws {
        let password = "synthetic-password-9d1f"
        let secrets = ["synthetic-secret-77ac", "Bearer synthetic-header-51be"]
        var shown: [String] = []
        var token = ""
        try await withSettings { app in
            let tokens = TokensModel(session: app.session)
            var new = NewToken()
            new.name = "my-agent"
            let value = try await tokens.create(new)
            token = value.value
            let setup = ClientSetup(.codex, url: "https://purser.example.com/mcp", token: value)
            shown += ["\(value)", String(reflecting: value), "\(setup)", "\(setup.steps)"]

            let account = YourAccount(session: app.session)
            for current in [password, "suite-only-password-0001"] {
                do { _ = try await account.changePassword(from: current, to: password) } catch {
                    shown += ["\(error)", ErrorWords(error).sentence]
                }
            }
            let events = EventsModel(session: app.session)
            var draft = WebhookDraft(new: .generic)
            draft.secret = secrets[0]
            draft.headerValue = secrets[1]
            for url in ["http://receiver.example.com/hook", "https://receiver.example.com/two"] {
                draft.url = url
                do { try await events.save(draft) } catch {
                    shown += ["\(error)", ErrorWords(error).sentence]
                }
            }
            shown += ["\(draft)", String(reflecting: draft)]
        }
        #expect(shown.count >= 9, "both refusals were met")
        let log = await LogReport.collect(serverVersion: nil)
        let defaults = "\(UserDefaults.standard.dictionaryRepresentation())"
        for secret in [token, password] + secrets {
            #expect(!secret.isEmpty)
            #expect(!log.contains(secret) && !defaults.contains(secret))
            #expect(!shown.contains { $0.contains(secret) })
        }
        // The report masks a token it finds, so a masked one would be a token that was logged.
        #expect(!log.contains("[masked]"))
    }
}
