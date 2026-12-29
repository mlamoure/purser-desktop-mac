import Foundation
import Synchronization
import Testing

@testable import PurserKit

/// A clock the test moves.
private final class HandClock: Sendable {
    private let offset = Mutex(Duration.zero)
    private let start = ContinuousClock.now
    var now: ContinuousClock.Instant { start + offset.withLock { $0 } }
    func advance(by duration: Duration) { offset.withLock { $0 += duration } }
}

/// Remembers the order of what happened to the store, and can refuse to write.
private final class WatchedStore: SecretStore {
    let isPersistent = true
    private let inner = MemoryStore()
    private let refuses = Mutex(false)
    let onWrite: @Sendable () -> Void

    init(onWrite: @escaping @Sendable () -> Void = {}) { self.onWrite = onWrite }

    func refuse() { refuses.withLock { $0 = true } }
    func read(server: String) -> String? { inner.read(server: server) }
    func write(_ token: String, server: String) throws {
        onWrite()
        if refuses.withLock({ $0 }) { throw KeychainFailure(status: errSecNotAvailable) }
        inner.write(token, server: server)
    }
    func delete(server: String) { inner.delete(server: server) }
}

@Suite struct GrantTests {
    private func signedIn(
        _ purser: TestPurser, store: any SecretStore = MemoryStore(),
        clock: HandClock = HandClock(),
        onEvent: @escaping @Sendable (Grant.Event) -> Void = { _ in }
    ) async throws -> Grant {
        let server = ServerConnection(try purser.link())
        let metadata = try await server.discover(appVersion: TestPurser.version)
        let pkce = try PKCE()
        let back = "http://127.0.0.1:1/callback"
        let code = try purser.authorize(
            try server.authorizeURL(metadata, pkce: pkce, redirectURI: back, deviceName: "desk"))
        let tokens = try await server.exchange(
            code: code, pkce: pkce, redirectURI: back, at: metadata)
        let grant = Grant(
            server: server, metadata: metadata, store: store, refreshToken: tokens.refreshToken,
            now: { clock.now }, onEvent: onEvent)
        await grant.begin(with: tokens)
        return grant
    }

    private func resumed(_ purser: TestPurser, _ store: any SecretStore) async throws -> Grant {
        let server = ServerConnection(try purser.link())
        let metadata = try await server.discover(appVersion: TestPurser.version)
        let token = try #require(try await store.read(server: purser.address))
        return Grant(server: server, metadata: metadata, store: store, refreshToken: token)
    }

    /// Asks for the accounts this many times at once and expects every answer to be good.
    private func read(_ grant: Grant, times: Int = 1) async throws {
        try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<times {
                group.addTask { try await grant.send(.get("/accounts")).status }
            }
            for try await status in group { #expect(status == 200) }
        }
    }

    @Test func aFreshTokenIsUsedAsItIs() async throws {
        let purser = try await TestPurser()
        let grant = try await signedIn(purser)
        try await read(grant)
        #expect(purser.refreshes == 0)
        #expect(try await grant.credential().generation == 1)
    }

    @Test func fiftyRequestsAtExpiryShareOneRefresh() async throws {
        let purser = try await TestPurser()
        let clock = HandClock()
        let store = MemoryStore()
        let grant = try await signedIn(purser, store: store, clock: clock)
        clock.advance(by: .seconds(839))
        try await read(grant)
        #expect(purser.refreshes == 0)
        // 60 seconds before the 15 minutes are over.
        clock.advance(by: .seconds(2))
        try await read(grant, times: 50)
        #expect(purser.refreshes == 1)
        #expect(store.read(server: purser.address) == purser.state.with { $0.refreshToken })
        purser.expectNoReuse()
    }

    @Test func fiftyRefusedRequestsShareOneRefresh() async throws {
        let purser = try await TestPurser()
        let grant = try await signedIn(purser)
        purser.state.with { $0.accessToken = "replaced elsewhere" }
        try await read(grant, times: 50)
        #expect(purser.refreshes == 1)
        purser.expectNoReuse()
    }

    @Test func aGenerationThatWasReplacedIsNotRefreshedAgain() async throws {
        let purser = try await TestPurser()
        let grant = try await signedIn(purser)
        async let one = grant.unauthorized(generation: 1)
        async let other = grant.unauthorized(generation: 1)
        #expect(try await one.generation == 2)
        #expect(try await other.generation == 2)
        #expect(try await grant.unauthorized(generation: 1).generation == 2)
        #expect(purser.refreshes == 1)
    }

    @Test func aRequestThatStaysRefusedIsTriedTwiceOnly() async throws {
        let purser = try await TestPurser()
        let grant = try await signedIn(purser)
        // A route the token never opens, whatever its age.
        purser.state.with { $0.refusesReads = true }
        #expect(try await grant.send(.get("/accounts")).status == 401)
        #expect(purser.refreshes == 1)
    }

    @Test func theNewTokenIsStoredBeforeItIsUsed() async throws {
        let purser = try await TestPurser()
        let readsAtWrite = Mutex<[Int]>([])
        let store = WatchedStore {
            let reads = purser.state.with { $0.reads }
            readsAtWrite.withLock { $0.append(reads) }
        }
        let grant = try await signedIn(purser, store: store)
        purser.state.with { $0.accessToken = "replaced elsewhere" }
        try await read(grant, times: 5)
        #expect(readsAtWrite.withLock { $0 } == [0, 0])
    }

    @Test func aCancelledRequestDoesNotTakeTheRefreshWithIt() async throws {
        let purser = try await TestPurser()
        let clock = HandClock()
        let grant = try await signedIn(purser, clock: clock)
        clock.advance(by: .seconds(850))
        let request = Task { try await grant.send(.get("/accounts")) }
        await eventually("refreshes") { purser.refreshes > 0 }
        request.cancel()
        _ = try? await request.value
        try await read(grant)
        #expect(purser.refreshes == 1)
        purser.expectNoReuse()
    }

    @Test func aRelaunchResumesFromTheStoredTokenWithOneRefresh() async throws {
        let purser = try await TestPurser()
        let store = MemoryStore()
        _ = try await signedIn(purser, store: store)
        for launch in 1...3 {
            try await read(try await resumed(purser, store), times: 8)
            #expect(purser.refreshes == launch)
        }
        purser.expectNoReuse()
    }

    @Test func aServerThatIsBusyDoesNotEndTheSignIn() async throws {
        let purser = try await TestPurser()
        let store = MemoryStore()
        _ = try await signedIn(purser, store: store)
        let grant = try await resumed(purser, store)
        purser.state.with { $0.isUnavailable = true }
        let error = await #expect(throws: PurserError.self) { try await grant.credential() }
        guard case .refused(503, _, _, _, _) = error else {
            Issue.record("\(String(describing: error))")
            return
        }
        purser.state.with { $0.isUnavailable = false }
        try await read(grant)
    }

    @Test func anEndedSignInForgetsItsTokenAndAsksNothingMore() async throws {
        let purser = try await TestPurser()
        let store = MemoryStore()
        let events = Mutex<[Grant.Event]>([])
        let grant = try await signedIn(purser, store: store) { event in
            events.withLock { $0.append(event) }
        }
        purser.state.with { state in
            state.isRevoked = true
            state.accessToken = nil
        }
        await #expect(throws: PurserError.signedOut("")) { try await grant.send(.get("/accounts")) }
        #expect(store.read(server: purser.address) == nil)
        #expect(events.withLock { $0 } == [.stored(inMemoryOnly: true), .ended])
        await #expect(throws: PurserError.signedOut("")) { try await grant.credential() }
        #expect(purser.refreshes == 1)
        var heard = grant.credentials.makeAsyncIterator()
        #expect(await heard.next() == .some(nil))
        #expect(await heard.next() == nil)
    }

    @Test func listenersHearEveryNewCredentialAndTheEnd() async throws {
        let purser = try await TestPurser()
        let grant = try await signedIn(purser)
        var one = grant.credentials.makeAsyncIterator()
        var other = grant.credentials.makeAsyncIterator()
        #expect(await one.next()??.generation == 1)
        #expect(await other.next()??.generation == 1)
        _ = try await grant.unauthorized(generation: 1)
        #expect(await one.next()??.generation == 2)
        #expect(await other.next()??.generation == 2)
        await grant.end()
        #expect(await one.next() == .some(nil))
        #expect(await one.next() == nil)
    }

    @Test func aTokenIsRenewedWithoutARequest() async throws {
        let purser = try await TestPurser()
        // Short lives are renewed halfway.
        purser.state.with { $0.nextExpiresIn = 1 }
        let grant = try await signedIn(purser)
        // Asking does not renew it: the grant's own clock stands still.
        await eventually("is renewed") {
            (try? await grant.credential())?.generation == 2
        }
        #expect(purser.refreshes == 1)
    }

    @Test func signingOutDuringARefreshLeavesNothingBehind() async throws {
        let purser = try await TestPurser()
        let store = MemoryStore()
        let grant = try await signedIn(purser, store: store)
        let refresh = Task { try await grant.unauthorized(generation: 1) }
        await eventually("refreshes") { purser.refreshes > 0 }
        await grant.end()
        #expect(store.read(server: purser.address) == nil)
        #expect(await grant.revoke())
        #expect(purser.state.with { $0.revocations } == 1)
        _ = try? await refresh.value
        await #expect(throws: PurserError.signedOut("")) { try await grant.credential() }
        purser.expectNoReuse()
    }

    /// The app may quit before a hanging refresh ends.
    @Test func signingOutForgetsTheTokenAtOnce() async throws {
        let purser = try await TestPurser()
        let store = MemoryStore()
        let grant = try await signedIn(purser, store: store)
        let gate = TestPurser.Gate()
        purser.state.with { $0.gate = gate }
        let queued = Task { try await grant.unauthorized(generation: 1) }
        await eventually("refreshes") { purser.refreshes > 0 }
        let ending = Task { await grant.end() }
        // While the server still holds its answer.
        await eventually("forgets") { store.read(server: purser.address) == nil }
        gate.open()
        // The request that waited does not go out with the new token.
        await #expect(throws: PurserError.signedOut("")) { try await queued.value }
        await ending.value
        #expect(store.read(server: purser.address) == nil)
        // The new token is what the server is told about.
        #expect(await grant.revoke())
        #expect(purser.state.with { $0.isRevoked })
        purser.expectNoReuse()
    }

    @Test func nothingIsStoredAfterSigningOut() async throws {
        let purser = try await TestPurser()
        let writes = Mutex(0)
        let store = WatchedStore { writes.withLock { $0 += 1 } }
        let grant = try await signedIn(purser, store: store)
        let gate = TestPurser.Gate()
        purser.state.with { $0.gate = gate }
        let refresh = Task { try await grant.unauthorized(generation: 1) }
        await eventually("refreshes") { purser.refreshes > 0 }
        let ending = Task { await grant.end() }
        await eventually("forgets") { store.read(server: purser.address) == nil }
        gate.open()
        await ending.value
        _ = try? await refresh.value
        #expect(writes.withLock { $0 } == 1)
    }

    @Test func aStoreThatRefusesLeavesTheTokenInMemory() async throws {
        let purser = try await TestPurser()
        let store = WatchedStore()
        let events = Mutex<[Grant.Event]>([])
        let grant = try await signedIn(purser, store: store) { event in
            events.withLock { $0.append(event) }
        }
        store.refuse()
        _ = try await grant.unauthorized(generation: 1)
        _ = try await grant.unauthorized(generation: 2)
        try await read(grant)
        // Not the spent token either: it would end the sign-in at the next launch.
        #expect(store.read(server: purser.address) == nil)
        #expect(
            events.withLock { $0 } == [
                .stored(inMemoryOnly: false), .stored(inMemoryOnly: true),
                .stored(inMemoryOnly: true),
            ])
        purser.expectNoReuse()
    }

    @Test func noErrorRepeatsAToken() async throws {
        let purser = try await TestPurser()
        let store = MemoryStore()
        let grant = try await signedIn(purser, store: store)
        purser.state.with { state in
            state.isRevoked = true
            state.accessToken = nil
        }
        // The stand-in puts the refused token in its answer.
        let error = await #expect(throws: (any Error).self) { try await grant.credentialAfter401() }
        var text = "\(String(describing: error)) \(String(reflecting: error))"
        dump(error, to: &text)
        dump(grant, to: &text)
        #expect(!text.contains("purser_rt") && !text.contains("secret"))
    }
}

extension Grant {
    fileprivate func credentialAfter401() async throws -> Credential {
        try await unauthorized(generation: 1)
    }
}
