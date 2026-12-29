import Foundation
import Synchronization

/// What a request, or the live socket, identifies this device with. Printing one never shows the
/// token.
public struct Credential: Equatable, Sendable, Redacted {
    public let token: String
    /// One more after every refresh.
    public let generation: Int

    public var description: String { "Credential(generation: \(generation))" }
}

/// This device's sign-in on one server.
///
/// The access token lives here, in memory only. The refresh token is spent by every refresh, and
/// the server ends the sign-in if a spent one comes back. So there is one `Grant` per sign-in, one
/// refresh at a time in it, and a new refresh token is stored before its access token is used.
public final class Grant: PurserBackend {
    /// What `ConnectFlow` acts on.
    enum Event: Equatable, Sendable {
        /// The server ended the sign-in.
        case ended
        case identityChanged(pinned: String, presented: String?)
        /// The refresh token was stored, or could only be kept in memory.
        case stored(inMemoryOnly: Bool)
    }

    private struct State {
        var refreshToken: String
        var credential: Credential?
        /// When to replace the credential: before it expires.
        var renewAt: ContinuousClock.Instant?
        var generation = 0
        var refreshing: Task<Credential, any Error>?
        var renewal: Task<Void, Never>?
        var isOver = false
        var listeners: [UUID: AsyncStream<Credential?>.Continuation] = [:]
    }

    private let server: ServerConnection
    private let metadata: ServerMetadata
    private let store: any SecretStore
    private let now: @Sendable () -> ContinuousClock.Instant
    private let onEvent: @Sendable (Event) -> Void
    private let state: Mutex<State>

    /// From a stored refresh token. The first request refreshes.
    init(
        server: ServerConnection, metadata: ServerMetadata, store: any SecretStore,
        refreshToken: String,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        onEvent: @escaping @Sendable (Event) -> Void = { _ in }
    ) {
        self.server = server
        self.metadata = metadata
        self.store = store
        self.now = now
        self.onEvent = onEvent
        state = Mutex(State(refreshToken: refreshToken))
    }

    /// Takes the tokens of a new sign-in. Requests and `end` wait for it as for a refresh.
    func begin(with tokens: IssuedTokens) async {
        let keeping = state.withLock { state in
            let task = Task { try await self.keep(tokens) }
            state.refreshing = task
            return task
        }
        _ = try? await keeping.value
    }

    deinit {
        state.withLock { state in
            state.renewal?.cancel()
            for listener in state.listeners.values { listener.finish() }
        }
    }

    // MARK: Requests

    public func send(_ request: APIRequest) async throws -> APIAnswer {
        let first = try await credential()
        let answer = try await answer(to: request, with: first)
        guard answer.status == 401 else { return answer }
        // The old access token dies the moment another request's refresh succeeds.
        return try await self.answer(
            to: request, with: try await unauthorized(generation: first.generation))
    }

    private func answer(
        to request: APIRequest, with credential: Credential
    ) async throws -> APIAnswer {
        try await noticing { try await server.send(request, token: credential.token) }
    }

    /// Opens a socket on this server, under the same trust. It carries no token.
    public func webSocket(path: String) throws -> ServerSocket {
        try server.webSocket(path: path)
    }

    // MARK: The access token

    /// A token to use now, refreshed first when it is about to expire.
    public func credential() async throws -> Credential {
        try await credential { state in state.renewAt.map { now() < $0 } ?? false }
    }

    /// The server refused the token of this generation (401, or the socket closed with 4401).
    /// Refreshes, unless that was already done, and returns the token to try again with.
    public func unauthorized(generation: Int) async throws -> Credential {
        try await credential { state in state.generation != generation }
    }

    /// Every credential from now on, the current one first. Nil says the sign-in is over.
    public var credentials: AsyncStream<Credential?> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { listener in
            let id = UUID()
            state.withLock { state in
                if state.isOver {
                    listener.yield(nil)
                    listener.finish()
                    return
                }
                if let current = state.credential { listener.yield(current) }
                state.listeners[id] = listener
            }
            listener.onTermination = { [weak self] _ in
                self?.state.withLock { $0.listeners[id] = nil }
            }
        }
    }

    /// The current credential when it is good, else the one refresh everyone waits for. Finding
    /// out and starting it is one step under the lock, so there are never two.
    private func credential(isGood: (State) -> Bool) async throws -> Credential {
        enum Next {
            case use(Credential)
            case wait(Task<Credential, any Error>)
        }
        let next: Next = try state.withLock { state in
            if state.isOver { throw PurserError.signedOut("") }
            if let running = state.refreshing { return .wait(running) }
            if let current = state.credential, isGood(state) { return .use(current) }
            let spending = state.refreshToken
            // A task of its own: a request that is cancelled must not take the refresh with it.
            let task = Task { try await self.refresh(spending: spending) }
            state.refreshing = task
            return .wait(task)
        }
        switch next {
        case .use(let credential): return credential
        case .wait(let refresh): return try await refresh.value
        }
    }

    private func refresh(spending refreshToken: String) async throws -> Credential {
        let tokens: IssuedTokens
        do {
            tokens = try await noticing { try await server.refresh(refreshToken, at: metadata) }
        } catch {
            let isRefused = if case PurserError.signedOut = error { true } else { false }
            state.withLock { state in
                state.refreshing = nil
                // Together, so that nobody presents the refused token again.
                if isRefused { state.isOver = true }
            }
            if isRefused {
                Log.connect.notice("The server ended this sign-in.")
                await end()
                onEvent(.ended)
            }
            // After a lost answer the token may be spent, and the next try then signs out. The
            // server gives no way to tell, so there is nothing better to do.
            throw error
        }
        return try await keep(tokens)
    }

    /// Stores the refresh token, then lets the access token be used. After the person signed out it
    /// does neither: the new token is only kept for `revoke`.
    private func keep(_ tokens: IssuedTokens) async throws -> Credential {
        let issued = now()
        try state.withLock { try Self.replace(tokens, in: &$0) }
        let inMemoryOnly = await store(tokens.refreshToken)
        let lifetime = Duration.seconds(tokens.expiresIn)
        let good = lifetime > .seconds(120) ? lifetime - .seconds(60) : lifetime / 2
        let credential = try state.withLock { state in
            // Again: the person may have signed out while it was stored. `end` deletes it then.
            try Self.replace(tokens, in: &state)
            state.refreshing = nil
            state.generation += 1
            let credential = Credential(token: tokens.accessToken, generation: state.generation)
            state.credential = credential
            state.renewAt = issued + good
            state.renewal?.cancel()
            state.renewal = renew(after: good)
            for listener in state.listeners.values { listener.yield(credential) }
            return credential
        }
        onEvent(.stored(inMemoryOnly: inMemoryOnly))
        return credential
    }

    private static func replace(_ tokens: IssuedTokens, in state: inout State) throws {
        state.refreshToken = tokens.refreshToken
        if state.isOver {
            state.refreshing = nil
            throw PurserError.signedOut("")
        }
    }

    /// Returns whether the token is only in memory.
    private func store(_ refreshToken: String) async -> Bool {
        do {
            try await store.write(refreshToken, server: server.link.server.origin)
            return !store.isPersistent
        } catch {
            Log.keychain("stored", error)
            // What is there now is spent, and would end the sign-in at the next launch.
            try? await store.delete(server: server.link.server.origin)
            return true
        }
    }

    /// The live socket needs the next token before this one expires, whether or not a request
    /// asks. Tries again every 30 seconds when the server does not answer.
    private func renew(after delay: Duration) -> Task<Void, Never> {
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            while !Task.isCancelled {
                guard let generation = self?.state.withLock({ $0.generation }) else { return }
                do {
                    _ = try await self?.unauthorized(generation: generation)
                    return
                } catch PurserError.signedOut {
                    return
                } catch {
                    try? await Task.sleep(for: .seconds(30))
                }
            }
        }
    }

    private func noticing<T>(_ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let error as PurserError {
            if case .identityChanged(let pinned, let presented) = error {
                onEvent(.identityChanged(pinned: pinned, presented: presented))
            }
            throw error
        }
    }

    // MARK: The end

    /// Ends the sign-in on this Mac: no more requests, and the stored token is deleted at once, in
    /// case the app quits. Then waits for a refresh that is running, and deletes what it may have
    /// stored in the same moment.
    func end() async {
        let (running, listeners) = state.withLock { state in
            state.isOver = true
            state.credential = nil
            state.renewal?.cancel()
            defer { state.listeners = [:] }
            return (state.refreshing, state.listeners.values)
        }
        // Not under the lock, which finishing takes again.
        for listener in listeners {
            listener.yield(nil)
            listener.finish()
        }
        await forget()
        guard let running else { return }
        _ = try? await running.value
        await forget()
    }

    private func forget() async {
        do {
            try await store.delete(server: server.link.server.origin)
        } catch {
            Log.keychain("deleted", error)
        }
    }

    /// Asks the server to end this device's sign-in. Returns whether it did.
    func revoke() async -> Bool {
        let token = state.withLock { $0.refreshToken }
        do {
            try await server.revoke(token, at: metadata)
            return true
        } catch {
            Log.connect.notice("The server could not be told about signing out.")
            return false
        }
    }
}
