import Foundation
import Testing

@testable import PurserKit

@MainActor @Suite struct SetupModelTests {
    @MainActor private struct Place {
        let mac: TestMac
        let purser: TestPurser
        let server: TestSetup
        let session: AppSession
        var setup: SetupModel { session.setup }
        var connect: ConnectFlow { session.connect }
    }

    private func start(_ mac: TestMac, _ purser: TestPurser, _ server: TestSetup) -> Place {
        let session = AppSession(connect: mac.launch(), preferences: mac.preferences)
        session.start()
        return Place(mac: mac, purser: purser, server: server, session: session)
    }

    /// Paired with a server, and at the sign-in.
    private func pair(_ change: @Sendable (inout TestSetup.State) -> Void = { _ in }) async throws
        -> Place
    {
        let (purser, server, mac) = (try await TestPurser(), TestSetup(), TestMac())
        server.serve(purser)
        server.with(change)
        mac.browserAnswers(purser)
        let place = start(mac, purser, server)
        place.connect.open(purser.pinnedLink)
        await eventually("asks to confirm") {
            if case .confirm = place.connect.step { true } else { false }
        }
        // Nothing was asked of a server nobody has confirmed.
        #expect(server.with { !$0.requests.contains { $0.contains("/auth/") } })
        place.connect.trustServer(try purser.link())
        await eventually("knows whether it is new") {
            place.setup.server == .new || place.setup.server == .ready
        }
        return place
    }

    private var administrator: AdministratorDraft {
        var draft = AdministratorDraft()
        (draft.setupCode, draft.email) = (TestSetup.code, "admin@example.com")
        draft.password = TestSetup.password
        return draft
    }

    /// Set up as far as the key.
    private func begin() async throws -> Place {
        let place = try await pair()
        #expect(place.setup.isSettingUp && !place.session.isOpen)
        #expect(try await place.setup.createAdministrator(administrator))
        #expect(place.setup.notices == [SetupWords.created])
        place.connect.signIn()
        await eventually("comes to the key") { place.setup.step == .key }
        return place
    }

    @Test func aNewServerIsSetUpFromTheCodeToTheMainWindows() async throws {
        let place = try await begin()
        let setup = place.setup
        #expect(!place.session.isOpen && place.session.stage == .signedIn)
        // Continue does not pass the key.
        setup.goOn()
        #expect(setup.step == .key && !setup.canGoBack)
        let key = try #require(try await setup.readKey())
        #expect(key.value == TestSetup.key)
        try await setup.confirmKeyStored()
        #expect(setup.step == .feed && !setup.canGoBack)
        #expect(place.server.with { $0.isKeyRecorded })

        try await setup.connectFeed(setupToken: " c2V0dXA= ")
        #expect(setup.step == .map && setup.feed == .fetched)
        await eventually("lists the bank's accounts") {
            setup.accounts?.connections.flatMap(\.accounts).map(\.name) == ["Checking"]
        }
        setup.goOn()
        #expect(setup.step == .history)
        setup.goBack()
        #expect(setup.step == .map)
        setup.goOn()
        setup.goOn()
        #expect(setup.step == .agent && !place.session.isOpen)
        setup.goOn()
        #expect(setup.step == nil && place.session.isOpen && !setup.isSettingUp)
        #expect(SetupMark.load(from: place.mac.preferences) == nil)
    }

    @Test func skippingTheFeedSkipsItsAccounts() async throws {
        let place = try await begin()
        try await place.setup.confirmKeyStored()
        place.setup.goOn()
        #expect(place.setup.step == .history)
        place.setup.goBack()
        #expect(place.setup.step == .feed)
    }

    @Test func aFetchThatFailsNeverSpendsTheTokenTwice() async throws {
        let place = try await begin()
        try await place.setup.confirmKeyStored()
        place.server.with { $0.failsSync = true }
        await #expect(throws: PurserError.self) {
            try await place.setup.connectFeed(setupToken: "c2V0dXA=")
        }
        #expect(place.setup.feed == .unfetched(connection: "c1") && place.setup.step == .feed)
        // Also when the token is sent again.
        try await place.setup.connectFeed(setupToken: "c2V0dXA=")
        place.server.with { $0.failsSync = false }
        try await place.setup.fetchFeed()
        #expect(place.setup.step == .map)
        #expect(place.server.with { $0.tokensTaken } == ["c2V0dXA="])
    }

    // MARK: Resuming

    @Test func quittingResumesAtTheFirstStepThatIsOpen() async throws {
        let place = try await begin()
        let again = start(place.mac, place.purser, place.server)
        // Held from the first moment, so no main window flashes up.
        #expect(again.setup.holdsWindows && !again.session.isOpen)
        await eventually("comes back to the key") { again.setup.step == .key }
        try await again.setup.confirmKeyStored()
        again.setup.goOn()
        #expect(again.setup.step == .history)

        // The feed was passed over, and is not asked about again.
        let third = start(place.mac, place.purser, place.server)
        await eventually("comes back to the import") { third.setup.step == .history }
        third.setup.goOn()
        place.server.with { $0.hasToken = true }
        let last = start(place.mac, place.purser, place.server)
        await eventually("has nothing left") { last.session.isOpen }
        #expect(SetupMark.load(from: place.mac.preferences) == nil)
    }

    @Test func aFeedWithoutItsFirstFetchIsWhereItResumes() async throws {
        let place = try await begin()
        place.server.with {
            $0.isKeyRecorded = true
            $0.connections = TestSetup.connection(fetched: false)
        }
        let again = start(place.mac, place.purser, place.server)
        await eventually("comes back to the feed") { again.setup.step == .feed }
        #expect(again.setup.feed == .unfetched(connection: "c1"))
    }

    @Test func aReadThatFailsIsSaidAndTriedAgain() async throws {
        let place = try await begin()
        place.server.with { $0.failsReads = true }
        let again = start(place.mac, place.purser, place.server)
        await eventually("says so") { again.setup.problem != nil }
        #expect(again.setup.step == nil && !again.session.isOpen)
        place.server.with { $0.failsReads = false }
        again.setup.tryAgain()
        await eventually("goes on") { again.setup.step == .key && again.setup.problem == nil }
    }

    @Test func aSetupLeftOnAnotherDeviceResumesForAnAdministratorOnly() async throws {
        let left = try await pair { $0.needsSetup = false }
        #expect(!left.setup.isSettingUp)
        left.connect.signIn()
        await eventually("comes to the key") { left.setup.step == .key }

        let member = try await pair {
            $0.needsSetup = false
            $0.scopes = ["read", "write"]
        }
        member.connect.signIn()
        await eventually("opens") { member.session.isOpen }
        #expect(member.setup.step == nil)
    }

    @Test func anEstablishedServerOpensItsWindows() async throws {
        let place = try await pair {
            $0.needsSetup = false
            $0.accounts = #"[{"id":"a1"}]"#
        }
        place.connect.signIn()
        await eventually("opens") { place.session.isOpen }
        #expect(!place.setup.isSettingUp)
        // A start with a stored sign-in asks nothing about it.
        let again = start(place.mac, place.purser, place.server)
        #expect(!again.setup.holdsWindows && again.session.isOpen)
        await eventually("signs in") { again.session.stage == .signedIn }
        #expect(again.session.isOpen)
    }

    // MARK: Before the sign-in

    @Test func aWrongCodeLeavesTheServerNew() async throws {
        let place = try await pair()
        var draft = administrator
        draft.setupCode = "NO"
        await #expect(throws: SettingsProblem.self) {
            _ = try await place.setup.createAdministrator(draft)
        }
        #expect(place.setup.server == .new && place.setup.notices.isEmpty)
        #expect(SetupMark.load(from: place.mac.preferences) == nil)
    }

    @Test func aServerThatIsAlreadySetUpAsksForASignIn() async throws {
        let place = try await pair()
        place.server.with { $0.needsSetup = false }
        #expect(try await place.setup.createAdministrator(administrator) == false)
        #expect(place.setup.server == .ready)
        #expect(place.setup.notices == [SetupWords.alreadySetUp])
    }

    /// The server made the account, and nobody heard: it is not somebody else's.
    @Test func aLostAnswerSaysThatTheAccountMayBeTheirs() async throws {
        let place = try await pair()
        place.server.with { $0.losesAnswer = true }
        #expect(try await place.setup.createAdministrator(administrator) == false)
        #expect(place.setup.server == .ready)
        #expect(place.setup.notices == [SetupWords.maybeCreated, SetupWords.sessionLeft])
    }

    /// The server is away after it made the account, so the person tries again.
    @Test func tryingAgainAfterALostAnswerDoesNotBlameSomebodyElse() async throws {
        let place = try await pair()
        place.server.with { ($0.losesAnswer, $0.failsStatus) = (true, true) }
        await #expect(throws: SettingsProblem(SetupWords.setupLost)) {
            try await place.setup.createAdministrator(administrator)
        }
        #expect(place.setup.server == .new && place.setup.notices == [])
        place.server.with { ($0.losesAnswer, $0.failsStatus) = (false, false) }
        #expect(try await place.setup.createAdministrator(administrator) == false)
        #expect(place.setup.notices == [SetupWords.maybeCreated, SetupWords.sessionLeft])
    }

    /// The server answered, so nothing was made: whoever set it up since was somebody else.
    @Test func aRefusalIsNeverTakenForTheirAccount() async throws {
        let place = try await pair()
        place.server.with {
            $0.refusal = (403, [:], #"{"detail":"That setup code is not right."}"#)
            $0.needsSetup = false
        }
        #expect(try await place.setup.createAdministrator(administrator) == false)
        #expect(place.setup.notices == [SetupWords.alreadySetUp])
    }

    @Test func aResetTellsThePersonToSignIn() async throws {
        let place = try await pair { $0.needsSetup = false }
        await eventually("has the help page") { place.setup.passwordHelp != nil }
        var reset = PasswordReset()
        (reset.email, reset.code) = ("admin@example.com", TestSetup.resetCode)
        (reset.new, reset.again) = (TestSetup.password, TestSetup.password)
        try await place.setup.setPassword(reset)
        #expect(place.setup.notices == [SetupWords.resetDone])
        #expect(place.connect.step == .signIn(problem: nil) && place.connect.grant == nil)
        place.server.with { $0.refusesLogout = true }
        try await place.setup.setPassword(reset)
        #expect(place.setup.notices == [SetupWords.resetDone, SetupWords.sessionLeft])
    }

    /// From Settings, where the app asked the server nothing before a sign-in.
    @Test func aResetOfTheirOwnEndsThisSignInAndTellsThemWhy() async throws {
        let place = try await pair { $0.needsSetup = false }
        place.connect.signIn()
        await eventually("the person") { place.session.person != nil }
        let person = try #require(place.session.person)
        await place.setup.readPasswordHelp()
        #expect(place.setup.passwordHelp != nil)

        var reset = PasswordReset(email: "someone.else@example.com")
        reset.code = TestSetup.resetCode
        (reset.new, reset.again) = (TestSetup.password, TestSetup.password)
        #expect(try await place.setup.setPassword(reset) == false)
        #expect(place.setup.notices.isEmpty)

        reset.email = " \(person.email.uppercased()) "
        #expect(try await place.setup.setPassword(reset))
        await place.connect.signOut()
        await eventually("signed out") { place.session.stage == .signedOut }
        await eventually("asked") { place.setup.server == .ready }
        // The page to sign in says it.
        #expect(place.setup.notices == [SetupWords.resetDone])
    }

    // MARK: Nothing outlives its step

    @Test func noSecretAndNoTemporarySessionOutlivesItsStep() async throws {
        let place = try await begin()
        let key = try #require(try await place.setup.readKey())
        #expect(key.value == TestSetup.key)
        try await place.setup.confirmKeyStored()
        try await place.setup.connectFeed(setupToken: "c2V0dXAtdG9rZW4=")
        place.setup.goOn()

        // The server has no session but the app's own, and never saw a cookie.
        #expect(place.server.with { $0.opened } == 1)
        #expect(place.server.with { $0.sessions.isEmpty && !$0.sawCookie })
        // Neither the preferences, the Keychain nor the model holds any of them.
        var held = ""
        dump(place.setup, to: &held, maxDepth: 4)
        held += "\(place.mac.preferences.dictionaryRepresentation())"
        held += place.mac.store.read(server: try purserOrigin(place)) ?? ""
        for secret in [
            TestSetup.code, TestSetup.password, TestSetup.key, "c2V0dXAtdG9rZW4=",
            "temporary-session",
        ] { #expect(!held.contains(secret)) }
    }

    private func purserOrigin(_ place: Place) throws -> String {
        try place.purser.link().server.origin
    }
}
