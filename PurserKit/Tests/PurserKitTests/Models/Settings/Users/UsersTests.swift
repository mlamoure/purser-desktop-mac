import Foundation
import PurserAPI
import Testing

@testable import PurserKit

@MainActor @Suite struct UsersTests {
    private let now = try! Date("2026-12-24T12:00:00Z", strategy: .iso8601)

    private func user(
        password: Bool = true, signOn: Bool = false, codeEnds: String? = nil,
        email: String = "sam@example.com"
    ) throws -> ListedUser {
        ListedUser(
            id: "1", email: email, role: "member",
            created: try Date("2026-12-01T09:30:00Z", strategy: .iso8601), hasPassword: password,
            hasSignOn: signOn, issuer: signOn ? "https://auth.example.com/" : nil,
            codeEnds: try codeEnds.map { try Date($0, strategy: .iso8601) })
    }

    // Linux: access/words.rs, expired_and_outstanding_codes.
    @Test func howSomeoneSignsIn() throws {
        #expect(try user().ways(now: now) == ["password"])
        #expect(try user(password: false, signOn: true).ways(now: now) == ["oidc"])
        #expect(try user(signOn: true).ways(now: now) == ["password", "oidc"])
        #expect(try user(password: false).ways(now: now).isEmpty)
        // While there is a code, no password works.
        let waiting = try user(codeEnds: "2026-12-24T18:00:00Z")
        #expect(waiting.ways(now: now) == ["code not used yet"])
        #expect(
            plainSpaces(waiting.codeNote(testValues, now: now) ?? "")
                == "They have a one-time code, which works until Dec 24, 2026 at 6:00 PM.")
        let late = try user(codeEnds: "2026-12-24T12:00:00Z")
        #expect(late.ways(now: now) == ["code expired"])
        #expect(late.codeNote(testValues, now: now)?.contains("expired unused") == true)
        #expect(try user().codeNote(testValues, now: now) == nil)
    }

    @Test func voiceOverReadsWhenTheCodeEnds() throws {
        let waiting = try user(codeEnds: "2026-12-24T18:00:00Z")
        #expect(
            plainSpaces(waiting.spoken(testValues, now: now))
                == "sam@example.com, member, code not used yet, works until Dec 24, 2026 at "
                + "6:00 PM, created Dec 1, 2026 at 9:30 AM")
        #expect(try user(password: false).spoken(testValues, now: now).contains("no sign-in yet"))
    }

    @Test func onesOwnPasswordIsChangedAndAnothersReset() throws {
        #expect(try user().actions(me: "Sam@Example.com") == [.changePassword])
        #expect(try user().actions(me: "suite.admin@example.com") == [.resetPassword])
        #expect(
            try user(signOn: true).actions(me: "suite.admin@example.com")
                == [.resetPassword, .unlinkSignOn])
        #expect(try user(password: false, signOn: true).actions(me: nil) == [.unlinkSignOn])
        #expect(
            try user(signOn: true).unlinkQuestion.detail.hasSuffix(
                "Linked through https://auth.example.com/."))
    }

    @Test func aNewPersonGetsACodeOnce() async throws {
        try await withAdministrator { session, sent in
            let model = UsersModel(session: session)
            model.start()
            await eventually("listed") { model.users?.count == 5 }
            let issued = try #require(
                try await model.add(email: " alex@example.com ", role: .admin))
            #expect(
                sent.bodies("POST", "/users") == [
                    ["email": "alex@example.com", "role": "admin", "sso_only": false]
                ])
            #expect(issued.title == "One-time code for alex@example.com, shown once:")
            #expect(issued.handOver.hasPrefix("They have no password until they use this code."))
            #expect(issued.address == "https://purser.example.com/reset-password")
            await eventually("listed too") { model.users?.count == 6 }
            #expect(model.users?.last?.role == "admin")

            let sam = try #require(model.users?.first { $0.email == "sam@example.com" })
            let reset = try await model.resetPassword(of: sam)
            #expect(reset.handOver.hasPrefix("Their old password no longer works"))
            #expect(reset.code != issued.code)
            await eventually("waits for the code") {
                model.users?.first { $0.id == sam.id }?.ways(now: .now) == ["code not used yet"]
            }
        }
    }

    // Linux: access/words.rs, issued_code_words.
    @Test func someoneWhoOnlyUsesSSOGetsNoCode() throws {
        let created = Components.Schemas.UserCreated(
            createdAt: now, email: "jordan@example.com", hasOidc: false, hasPassword: false,
            id: "1", role: "member")
        #expect(IssuedCode(created) == nil)
    }

    @Test func aRefusalIsInTheServersWords() async throws {
        try await withAdministrator { session, _ in
            let model = UsersModel(session: session)
            for (email, words) in [
                ("sam@example.com", "Email already exists."), ("nobody", "must have an @-sign."),
            ] {
                let error = await #expect(throws: PurserError.self) {
                    _ = try await model.add(email: email, role: .member)
                }
                #expect(error.map { ErrorWords($0).sentence.hasSuffix(words) } == true)
            }
        }
    }

    private let losses: [(PurserError, isLost: Bool)] = [
        (.unreachable("it took too long to answer"), true), (.unreadable("code"), true),
        (.refused(status: 502, code: nil, message: "", retryAfter: nil), true),
        (.refused(status: 409, code: nil, message: "Only the host", retryAfter: nil), false),
        (.untrusted(""), false),
    ]

    /// Trying again would only say that the address is taken, and the code was in the answer.
    @Test func addingWithoutAnAnswerMayHaveHappened() async throws {
        for (error, isLost) in losses {
            let answer: SyntheticBackend.Handler = { _ in throw error }
            try await withAdministrator(answers: ["/users": answer]) { session, _ in
                do {
                    _ = try await UsersModel(session: session)
                        .add(email: " alex@example.com ", role: .member)
                    Issue.record("no error")
                } catch let lost as LostAnswer {
                    #expect(isLost, "\(error)")
                    #expect(lost.title == "alex@example.com may have been added.")
                    let words = ErrorWords(lost).sentence
                    #expect(words.contains("If they are in the list"))
                    #expect(words.contains("Reset Password… on their row for a new code"))
                } catch {
                    #expect(!isLost, "\(error)")
                }
            }
        }
    }

    /// The old password may already be dead, and the code was in the answer.
    @Test func aResetWithoutAnAnswerMayHaveHappened() async throws {
        for (error, isLost) in losses {
            let answer: SyntheticBackend.Handler = { _ in throw error }
            try await withAdministrator(answers: ["/users/{id}/password-reset": answer]) {
                session, _ in
                let sam = try user()
                do {
                    _ = try await UsersModel(session: session).resetPassword(of: sam)
                    Issue.record("no error")
                } catch let lost as LostAnswer {
                    #expect(isLost, "\(error)")
                    #expect(lost.title == "The password of sam@example.com may have been reset.")
                    let words = ErrorWords(lost).sentence
                    #expect(words.contains("may no longer work"))
                    #expect(words.contains("Reset it again for a new code"))
                } catch {
                    #expect(!isLost, "\(error)")
                }
            }
        }
    }

    /// The next person at this Mac sees neither the code nor what went wrong.
    @Test(arguments: [true, false])
    func whatArrivesAfterSigningOutIsDropped(_ isAnswered: Bool) async throws {
        let signedOut = DispatchSemaphore(value: 0)
        let answer: SyntheticBackend.Handler = { request in
            _ = signedOut.wait(timeout: .now() + 10)
            guard isAnswered else { throw PurserError.unreachable("") }
            return .synthetic(
                try SyntheticBackend.fixture("SettingsAdministrators/reset"), status: 201)
        }
        try await withAdministrator(answers: ["/users/{id}/password-reset": answer]) {
            session, sent in
            let (model, sam) = (UsersModel(session: session), try user())
            let reset = Task { _ = try await model.resetPassword(of: sam) }
            await eventually("asked") {
                !sent.requests("POST", "/users/1/password-reset").isEmpty
            }
            session.end()
            signedOut.signal()
            await #expect(throws: CancellationError.self) { try await reset.value }
        }
    }

    @Test func unlinkingLeavesThePerson() async throws {
        try await withAdministrator { session, sent in
            let model = UsersModel(session: session)
            model.start()
            await eventually("listed") { model.users != nil }
            let jordan = try #require(model.users?.first { $0.email == "jordan@example.com" })
            try await model.unlinkSignOn(of: jordan)
            #expect(sent.requests("DELETE", "/users/\(jordan.id)/oidc").count == 1)
            await eventually("unlinked") {
                model.users?.first { $0.id == jordan.id }?.ways(now: .now) == []
            }
        }
    }

    @Test func aCodeIsNeverPrintedLoggedOrKept() async throws {
        try await withAdministrator { session, _ in
            let model = UsersModel(session: session)
            let issued = try #require(
                try await model.add(email: "alex@example.com", role: .member))
            let code = issued.code
            #expect(!code.isEmpty)
            for text in [printed(issued), printed(model)] {
                #expect(!text.contains(code))
            }
            #expect(!(await LogReport.collect(serverVersion: nil)).contains(code))
            #expect(!"\(session.preferences.dictionaryRepresentation())".contains(code))
        }
    }
}
