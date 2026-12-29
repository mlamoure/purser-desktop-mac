import Foundation
import Testing

@testable import PurserKit

/// Creating the first administrator and using a one-time code, as the Linux client's bootstrap
/// tests have it, against a server over HTTPS with its own authority.
@Suite struct BootstrapTests {
    private func administrator(_ code: String = TestSetup.code) -> AdministratorDraft {
        var draft = AdministratorDraft()
        (draft.setupCode, draft.email) = (" \(code)\n", " admin@example.com ")
        draft.password = TestSetup.password
        return draft
    }

    private func reset(_ code: String = TestSetup.resetCode) -> PasswordReset {
        var reset = PasswordReset()
        (reset.email, reset.code) = ("admin@example.com", code)
        (reset.new, reset.again) = (TestSetup.password, TestSetup.password)
        return reset
    }

    private func server() async throws -> (TestPurser, TestSetup, ServerConnection) {
        let (purser, setup) = (try await TestPurser(), TestSetup())
        setup.serve(purser)
        return (purser, setup, ServerConnection(try purser.link()))
    }

    private func sentence(_ work: () async throws -> Void) async -> String {
        do { try await work() } catch { return ErrorWords(error).sentence }
        return ""
    }

    // MARK: What can be sent

    @Test func aResetKeepsThePasswordsSpacesAndNeedsTheSamePasswordTwice() throws {
        var reset = PasswordReset()
        #expect(reset.hint == "Enter your email.")
        reset.email = "admin@example.com "
        #expect(reset.hint == "Enter the one-time code.")
        reset.code = " EXAMPLE "
        (reset.new, reset.again) = ("short", "short")
        #expect(reset.hint == "The new password needs at least 8 characters.")
        (reset.new, reset.again) = (" example ", "example")
        #expect(reset.hint == "The two passwords are not the same.")
        reset.again = " example "
        #expect(reset.hint == nil)
        #expect(
            reset.body == [
                "email": "admin@example.com", "code": "EXAMPLE", "new_password": " example ",
            ])
        reset.forgetSecrets()
        #expect(reset.code + reset.new + reset.again == "" && !reset.email.isEmpty)
    }

    @Test func anAdministratorNeedsACodeAnEmailAndEightCharacters() {
        var draft = AdministratorDraft()
        #expect(draft.hint == "Enter the setup code.")
        draft.setupCode = "x"
        #expect(draft.hint == "Enter your email.")
        draft.email = "admin@example.com"
        draft.password = "1234567"
        #expect(draft.hint == "The password needs at least 8 characters.")
        draft.password = "12345678"
        #expect(draft.hint == nil)
        #expect(!"\(draft)".contains("12345678"))
        var dumped = ""
        dump(draft, to: &dumped)
        #expect(!dumped.contains("12345678"))
        draft.forgetSecrets()
        #expect(draft.setupCode + draft.password == "" && draft.email == "admin@example.com")
    }

    // MARK: The temporary session

    @Test func onlyASessionCookieWithAValueCounts() throws {
        func session(_ line: String) throws -> TemporarySession? {
            TemporarySession(
                try #require(
                    HTTPURLResponse(
                        url: URL(string: "https://purser.example.com/auth/setup")!, statusCode: 201,
                        httpVersion: nil, headerFields: ["Set-Cookie": line])))
        }
        #expect(try session("unused=1; Path=/") == nil)
        #expect(try session("purser_session=; Max-Age=0; Path=/") == nil)
        let found = try #require(
            try session("unused=1; Path=/, purser_session=fixture; HttpOnly; Secure; Path=/"))
        #expect(!"\(found)".contains("fixture") && !String(reflecting: found).contains("fixture"))
    }

    @Test func theSessionSetupOpensIsEndedAtOnce() async throws {
        let (purser, setup, server) = try await server()
        defer { purser.stop() }
        #expect(try await server.needsSetup())
        let created = try await server.createAdministrator(administrator())
        #expect(created == .new(sessionEnded: true))
        #expect(setup.with { $0.opened } == 1 && setup.with { $0.sessions.isEmpty })
        #expect(!setup.with { $0.sawCookie })
        #expect(try await server.needsSetup() == false)
        #expect(try await server.createAdministrator(administrator()) == .alreadySetUp)
    }

    @Test func theSessionAResetOpensIsEndedAtOnce() async throws {
        let (purser, setup, server) = try await server()
        defer { purser.stop() }
        #expect(try await server.setPassword(reset()))
        #expect(setup.with { $0.opened } == 1 && setup.with { $0.sessions.isEmpty })
        setup.with { $0.refusesLogout = true }
        #expect(try await server.setPassword(reset()) == false)
    }

    // MARK: Refusals

    @Test func aRefusalIsInTheServersWords() async throws {
        let (purser, setup, server) = try await server()
        defer { purser.stop() }
        let wrong = await sentence { _ = try await server.createAdministrator(administrator("NO")) }
        #expect(wrong == "That setup code is not right.")
        let expired = await sentence { _ = try await server.setPassword(reset("NO")) }
        #expect(expired == "That email and code do not match, or it has expired.")
        setup.with {
            $0.refusal = (
                429, ["Retry-After": "45"],
                #"{"detail":"too many wrong setup codes; try again in 45 seconds"}"#
            )
        }
        let wait = await sentence { _ = try await server.createAdministrator(administrator()) }
        #expect(wait == "Too many wrong setup codes; try again in 45 seconds.")
    }

    @Test(arguments: [403, 422, 429, 500])
    func aRefusalNeverRepeatsASecret(status: Int) async throws {
        let (purser, setup, server) = try await server()
        defer { purser.stop() }
        // A code can come back written another way.
        for echo in [TestSetup.code.lowercased().replacing("-", with: " "), TestSetup.password] {
            setup.with { $0.refusal = (status, [:], #"{"detail":"no: \#(echo)"}"#) }
            let said = await sentence {
                _ = try await server.createAdministrator(administrator())
            }
            #expect(!said.isEmpty && !said.contains(echo))
        }
        for echo in [TestSetup.resetCode, TestSetup.password] {
            setup.with { $0.refusal = (status, [:], #"{"detail":"no: \#(echo)"}"#) }
            let said = await sentence { _ = try await server.setPassword(reset()) }
            #expect(!said.isEmpty && !said.contains(echo))
        }
    }

    @Test func aLostAnswerSaysThatNobodyKnows() async throws {
        let (purser, setup, server) = try await server()
        setup.with { $0.losesAnswer = true }
        let lost = await sentence { _ = try await server.setPassword(reset()) }
        #expect(lost.contains("Could not confirm whether the password changed."))
        purser.stop()
        let away = await sentence { _ = try await server.setPassword(reset()) }
        #expect(away == lost)
    }
}
