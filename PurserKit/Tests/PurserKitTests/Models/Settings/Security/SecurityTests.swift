import Foundation
import Synchronization
import Testing

@testable import PurserKit

@MainActor @Suite struct SecurityTests {
    private nonisolated static let secret = "synthetic-client-secret"

    private func settings(
        issuer: JSONValue = nil, client: JSONValue = nil, addsUnknown: Bool = false,
        encryption: [String: JSONValue] = [:]
    ) throws -> SecuritySettings {
        let config = try Coding.decoder.decode(
            JSONValue.self, from: SyntheticBackend.fixture("Settings/config"))
        return try decoded(
            config.with([
                "values": config["values"]!.with([
                    "oidc_issuer": issuer, "oidc_client_id": client,
                    "oidc_auto_provision": .bool(addsUnknown),
                    // A server never sends it. If one did, the app must not take it.
                    "oidc_client_secret": .string(Self.secret),
                ]), "encryption": config["encryption"]!.with(encryption),
            ]))
    }

    private func decoded<T: Decodable>(_ value: JSONValue) throws -> T {
        try Coding.decoder.decode(T.self, from: Coding.encoder.encode(value))
    }

    // Linux: server_security.rs, no_secret_prefill_or_empty_replacement.
    @Test func theSecretIsNeverPrefilledNorReplacedByNothing() throws {
        var draft = SignOnDraft(try settings(issuer: "https://auth.example.com/").signOn)
        #expect(draft.secret.isEmpty && !draft.hasChanges)
        draft.issuer = "  "
        draft.secret = " "
        #expect(draft.changes == ["oidc_issuer": nil])
    }

    // Linux: isolated_secret_replacement_and_provisioning.
    @Test func onlyWhatChangedIsSent() throws {
        var draft = SignOnDraft(try settings().signOn)
        draft.secret = " new value "
        draft.addsUnknown = true
        #expect(
            draft.changes == ["oidc_client_secret": "new value", "oidc_auto_provision": true])
        draft = SignOnDraft(
            try settings(issuer: "https://auth.example.com/", client: "purser").signOn)
        draft.clientID = "purser-2"
        #expect(draft.changes == ["oidc_client_id": "purser-2"])
    }

    private func enabled(
        _ issuer: String = "https://auth.example.com/", isEnabled: Bool = true
    ) -> SignOnDraft {
        SignOnDraft(
            SignOnSettings(
                isEnabled: isEnabled, issuer: issuer.isEmpty ? nil : issuer, clientID: "purser",
                isSecretSet: true, addsUnknown: false))
    }

    @Test func turningSignOnOffOrElsewhereAsksFirst() throws {
        for field in [\SignOnDraft.issuer, \.clientID] {
            var draft = enabled()
            #expect(draft.question == nil)
            draft[keyPath: field] = " "
            let off = try #require(draft.question)
            #expect(off.title == "Turn off single sign-on?" && off.action == "Turn Off")
            draft[keyPath: field] = "https://other.example.com/"
            let change = try #require(draft.question)
            #expect(change.action == "Change")
            for question in [off, change] {
                #expect(question.detail.contains("People who sign in only through single sign-on"))
                #expect(question.detail.contains("you cannot give them a one-time code"))
                #expect(question.detail.contains("includes you"))
            }
            // Nobody signs in through what is off.
            var unused = enabled(isEnabled: false)
            unused[keyPath: field] = "https://other.example.com/"
            #expect(unused.question == nil)
        }
        var draft = enabled()
        draft.addsUnknown = true
        #expect(draft.question == nil)
        #expect(!SignOnSettings.help.contains("lock you out"))
    }

    /// A wrong one ends single sign-on for everyone, as a wrong issuer does.
    @Test func anotherSecretAloneAsksFirst() throws {
        var draft = enabled()
        draft.secret = " new-secret "
        let question = try #require(draft.question)
        #expect(question.title == "Replace the client secret?" && question.action == "Replace")
        #expect(question.detail.contains("People who sign in only through single sign-on"))
        #expect(question.detail.contains("includes you"))
        #expect(!"\(question)".contains("new-secret"))
        // Blanks are not sent.
        draft.secret = "  "
        #expect(draft.question == nil)
        // Turning it off is said as that, whatever else is typed.
        draft.secret = "new-secret"
        draft.issuer = ""
        #expect(draft.question?.action == "Turn Off")
        // The first secret takes nothing from anyone.
        var unused = enabled(isEnabled: false)
        unused.secret = "new-secret"
        #expect(unused.question == nil)
    }

    /// Purser would send the saved secret to the new provider.
    @Test func aNewProviderNeedsItsOwnSecret() {
        for issuer in [
            "https://other.example.com/", "http://auth.example.com/",
            "https://auth.example.com:8443",
            "https://auth.example.com@other.example.com/", "other",
        ] {
            var draft = enabled()
            draft.issuer = issuer
            #expect(draft.secretProblem != nil, "\(issuer)")
            draft.secret = "new"
            #expect(draft.secretProblem == nil, "\(issuer)")
            // Nor by way of no issuer at all.
            draft = enabled("", isEnabled: false)
            draft.issuer = issuer
            #expect(draft.secretProblem != nil, "\(issuer)")
        }
        for issuer in ["", "https://AUTH.example.com:443/other/", " https://auth.example.com "] {
            var draft = enabled()
            draft.issuer = issuer
            #expect(draft.secretProblem == nil, "\(issuer)")
        }
    }

    @Test func aShorterLimitAsksFirst() async throws {
        #expect(SessionLimit.idle.question(from: 8, to: 9) == nil)
        #expect(SessionLimit.idle.question(from: 8, to: 8) == nil)
        let idle = try #require(SessionLimit.idle.question(from: 8, to: 1))
        #expect(idle.title == "Shorten the idle timeout to 1 hour?" && idle.action == "Shorten")
        #expect(idle.detail.contains("signed out at once, for everyone"))
        // The server gives a browser its end when it signs in, and an app at each use.
        let session = try #require(SessionLimit.session.question(from: 7, to: 3))
        #expect(session.title == "Shorten the session lifetime to 3 days?")
        #expect(session.detail.contains("signed in now keep"))
        #expect(
            try #require(SessionLimit.app.question(from: 90, to: 30)).detail.contains("30 days"))

        try await withAdministrator { session, _ in
            let model = SecurityModel(session: session)
            model.start()
            await eventually("read") { model.settings != nil }
            #expect(model.question(.idle, typed: " 1 ") != nil)
            #expect(model.question(.idle, typed: "12") == nil)
            #expect(model.question(.idle, typed: "0") == nil, "it is refused instead")
        }
    }

    // Web: Reachability.tsx, ProxyChecks. The web says to open the page at the public address.
    @Test func theProxyIsCheckedFromTheAppOnceEachTimeThePaneComesUp() async throws {
        final class Asked: Sendable {
            let list = Mutex<[String]>([])
        }
        let network = try Coding.decoder.decode(
            JSONValue.self, from: SyntheticBackend.fixture("Settings/network"))
        let answers: [String: SyntheticBackend.Handler] = [
            "/config/network": { _ in
                try .synthetic(
                    network.with([
                        "reach": "reverse_proxy", "public_url": "https://purser.example.com",
                        "via_proxy": false,
                    ]))
            }
        ]
        try await withAdministrator(answers: answers) { session, sent in
            let asked = Asked()
            let model = SecurityModel(session: session) { address in
                asked.list.withLock { $0.append(address) }
                return .notApplied
            }
            model.start()
            await eventually("checked") { model.proxyCheck == .notApplied }
            #expect(model.advice?.contains { $0.sentence.contains("does not apply") } == true)
            // A read that comes again does not ask again.
            let reads = sent.requests("GET", "/config/network").count
            session.reads?.refresh("/config/network")
            await eventually("read again") {
                sent.requests("GET", "/config/network").count > reads
            }
            #expect(asked.list.withLock { $0 } == ["https://purser.example.com"])
            model.stop()
            model.start()
            await eventually("asked again") { asked.list.withLock { $0.count } == 2 }
        }
    }

    // Linux: what_is_encrypted_is_one_item_a_phrase (L127).
    @Test func whatIsEncryptedIsAListInTheServersWords() throws {
        let scopes = ["payee names", "rules' text, payees and notes"]
        let some = try settings(encryption: [
            "encrypted_scopes": ["payee names", .string(scopes[1])]
        ])
        #expect(some.encryption.scopes == scopes)
        #expect(try settings(encryption: ["encrypted_scopes": nil]).encryption.scopes.isEmpty)
    }

    @Test func theEncryptionsStateAndWhoSavedTheKey() throws {
        let on = try settings().encryption
        #expect(on.status == "On")
        #expect(on.savedLine(testValues) == "Key saved by an administrator: not yet.")
        #expect(on.check == "Key fingerprint \(on.fingerprint) · self-check (canary) passed.")
        let failed = try settings(encryption: [
            "field_encryption_active": false, "canary_ok": false,
            "key_acknowledged_at": "2026-12-02T08:00:00Z",
        ]).encryption
        #expect(failed.status == "Check failed")
        #expect(failed.explanation.contains("PURSER_ENCRYPTION_KEY"))
        #expect(
            plainSpaces(failed.savedLine(testValues))
                == "Key saved by an administrator: Dec 2, 2026 at 8:00 AM.")
    }

    // Linux: retention_and_session_limits_match_the_server, without the retention this app leaves
    // out.
    @Test(arguments: SessionLimit.allCases) func aLimitTakesWhatTheServerDoes(
        _ limit: SessionLimit
    ) {
        let (low, high) = (limit.range.lowerBound, limit.range.upperBound)
        for (number, isTaken) in [(low - 1, false), (low, true), (high, true), (high + 1, false)] {
            #expect((limit.value("\(number)") != nil) == isTaken)
        }
        for text in ["", "7.5", "-3", "7 days", "seven", "٧"] { #expect(limit.value(text) == nil) }
        #expect(limit.value(" 7 ") == 7)
        #expect(limit.problem.contains("must be between \(low) and \(high)"))
    }

    @Test func aLimitIsSentAlone() async throws {
        try await withAdministrator { session, sent in
            let model = SecurityModel(session: session)
            model.start()
            await eventually("read") { model.settings != nil && model.reach != nil }
            #expect(model.settings?[.session] == 7)
            try await model.set(.session, typed: " 14 ")
            #expect(model.settings?[.session] == 14)
            // The value it has, and what the server would refuse, are not sent.
            try await model.set(.session, typed: " 14 ")
            for typed in ["721", "", "a day"] {
                let error = await #expect(throws: SettingsProblem.self) {
                    try await model.set(.idle, typed: typed)
                }
                #expect(error?.sentence == SessionLimit.idle.problem)
            }
            #expect(sent.bodies("PUT", "/config") == [["session_ttl_days": 14]])
        }
    }

    /// Also when the refusal begins with it, and the sentence would give it a capital.
    @Test(arguments: ["bad value \(secret)", "\(secret) is refused"])
    func aRefusedSecretIsNotRepeated(_ refused: String) async throws {
        let refusal: SyntheticBackend.Handler = { request in
            guard request.method == "PUT" else {
                return .synthetic(try SyntheticBackend.fixture("Settings/config"))
            }
            let body: JSONValue = [
                "detail": [["msg": .string(refused), "loc": ["body"]]]
            ]
            return .synthetic(try Coding.encoder.encode(body), status: 422)
        }
        try await withAdministrator(answers: ["/config": refusal]) { session, _ in
            let model = SecurityModel(session: session)
            var draft = SignOnDraft(try settings().signOn)
            draft.secret = " \(Self.secret) "
            #expect(!printed(draft).contains(Self.secret))
            let error = await #expect(throws: SettingsProblem.self) { try await model.save(draft) }
            let problem = try #require(error)
            let words = ErrorWords(problem)
            #expect(words.sentence == "Check the form values.")
            #expect(words.details == nil && !printed(problem).contains(Self.secret))
            #expect(!(await LogReport.collect(serverVersion: nil)).contains(Self.secret))
            #expect(!"\(session.preferences.dictionaryRepresentation())".contains(Self.secret))
        }
    }

    @Test func theKeyIsShownUntilItIsConfirmed() async throws {
        try await withAdministrator { session, sent in
            let model = SecurityModel(session: session)
            model.start()
            await eventually("read") { model.settings != nil }
            let key = try #require(try await model.readKey())
            #expect(key.value.count == 44)
            #expect(key.fingerprint == model.settings?.encryption.fingerprint)
            for text in [printed(key), printed(model)] {
                #expect(!text.contains(key.value))
            }
            #expect(!(await LogReport.collect(serverVersion: nil)).contains(key.value))
            #expect(
                !"\(session.preferences.dictionaryRepresentation())".contains(key.value))
            try await model.confirmKeyStored()
            #expect(sent.requests("POST", "/auth/encryption-key/ack").count == 1)
            await eventually("saved") { model.settings?.encryption.keySaved != nil }
            // Someone else's window still offers it: the server no longer shows it.
            #expect(try await model.readKey() == nil)
        }
    }
}
