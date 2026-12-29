import Foundation
import Observation

/// Why connecting stopped, in a sentence for the person.
public enum ConnectProblem: Equatable, Sendable {
    /// macOS keeps this app off the local network. Only the person can change that.
    case localNetworkDenied(String)
    /// This app or the server needs an update before they work together.
    case version(VersionProblem)
    case other(String)

    public var sentence: String {
        switch self {
        case .localNetworkDenied(let sentence), .other(let sentence): sentence
        case .version(let problem): problem.sentence
        }
    }
}

/// Where connecting stands.
public enum ConnectStep: Equatable, Sendable {
    /// No server yet: asks for a connection link or an address.
    case link(problem: ConnectProblem?)
    /// Reading what the server says about itself.
    case checking
    /// Asks "Is this your Purser?". Nothing is trusted until `trustServer`.
    case confirm(ConnectLink, serverVersion: String)
    /// Paired, and not signed in.
    case signIn(problem: ConnectProblem?)
    /// The browser is open at this address.
    case waiting(authorizeURL: URL)
    /// Using the stored sign-in.
    case resuming
    /// Paired and signed in, but the server cannot be used now.
    case offline(ConnectProblem)
    /// The server does not present the pinned authority. Fingerprints are in groups of four.
    case identityChanged(pinned: String, presented: String?)
    case signedIn
}

/// Connects this app to one server and signs it in, from a link to a `Grant`.
///
///     link ─▶ checking ─▶ confirm ─▶ signIn ─▶ checking ─▶ waiting ─▶ signedIn
///     (launch, paired) resuming ─▶ signedIn, or signIn, offline, identityChanged
@MainActor @Observable public final class ConnectFlow {
    public private(set) var step: ConnectStep
    /// The sign-in every request goes through. Nil unless `step` was `signedIn`.
    public private(set) var grant: Grant?
    /// The person signed in since the app started: the sign-in is not one that was stored.
    public private(set) var isNewSignIn = false
    /// The server this app is paired with.
    public private(set) var server: ConnectLink?
    /// Sent at the next sign-in, and shown in the server's Signed-in devices.
    public var deviceName: String
    /// Why the last link was not taken, when `step` stayed as it was.
    public private(set) var linkProblem: ConnectProblem?
    /// The sign-in could not be stored, so it ends when the app quits.
    public private(set) var tokenIsMemoryOnly = false

    @ObservationIgnored private let store: any SecretStore
    @ObservationIgnored private let openURL: (URL) -> Void
    @ObservationIgnored private let preferences: UserDefaults
    @ObservationIgnored private let appVersion: String
    /// Asks a server what it is. Only a test gives another one.
    @ObservationIgnored private let discover: Discover
    typealias Discover = @Sendable (ServerConnection, String) async throws -> ServerMetadata
    /// The one grant of this pairing, also while the server is offline: a second one could spend a
    /// refresh token twice.
    @ObservationIgnored private var held: Grant?
    /// What the app is doing now. Starting something else cancels it.
    @ObservationIgnored private var work: Task<Void, Never>?
    /// `work` is about a link to another server, up to and including `confirm`.
    @ObservationIgnored private var isCheckingLink = false
    /// The last sign-in being removed from this Mac. The next work waits for it.
    /// Its value is whether a sign-in was stored that was not in use, so the server was not told.
    @ObservationIgnored private var ending: Task<Bool, Never>?

    public convenience init(store: any SecretStore, openURL: @escaping (URL) -> Void) {
        self.init(
            store: store, openURL: openURL, preferences: .standard, appVersion: AppVersion.current)
    }

    init(
        store: any SecretStore, openURL: @escaping (URL) -> Void, preferences: UserDefaults,
        appVersion: String,
        discover: @escaping Discover = { try await $0.discover(appVersion: $1) }
    ) {
        self.discover = discover
        self.store = store
        self.openURL = openURL
        self.preferences = preferences
        self.appVersion = appVersion
        let paired = Pairing.load(from: preferences)
        server = paired?.link
        deviceName = paired?.deviceName ?? DeviceName.standard
        step = paired == nil ? .link(problem: nil) : .resuming
    }

    // MARK: Connecting

    /// A link or an address, pasted or opened. Another server than the paired one is only taken
    /// after `trustServer`.
    ///
    /// Any web page can open a link, so one that fails never costs a paired server its place: the
    /// step comes back, and `linkProblem` says why. With no server, `link` says it itself.
    public func open(_ input: String) {
        linkProblem = nil
        let link: ConnectLink
        do {
            link = try ConnectLink(parsing: input)
        } catch {
            let problem = Words.problem(error, host: "")
            if case .link = step { step = .link(problem: problem) } else { linkProblem = problem }
            return
        }
        if case .confirm(let displayed, _) = step {
            // The person is comparing what is displayed.
            if link != displayed { linkProblem = .other(Words.oneAtATime) }
            return
        }
        if let server, server.server == link.server, server.pin != nil || server == link {
            // Only Re-pair forgets a pin.
            if let other = link.pin, other != server.pin {
                linkProblem = .other(Words.otherAuthority(host: link.hostLine))
                return
            }
            if !isSigningIn { resume() }
            return
        }
        if isSigningIn {
            linkProblem = .other(Words.oneAtATime)
            return
        }
        start(.checking) { [self] in
            do {
                let metadata = try await discover(ServerConnection(link), appVersion)
                try Task.checkCancellation()
                if Self.asksFirst(input, paired: server) {
                    step = .confirm(link, serverVersion: metadata.version)
                } else {
                    pair(link)
                }
            } catch is CancellationError {
            } catch {
                if Task.isCancelled { return }
                if server == nil {
                    step = .link(problem: Words.problem(error, host: link.hostLine, isNew: true))
                } else {
                    // Signed in as before, or the start the link came in on is done again.
                    resume()
                    linkProblem = Words.linkFailed(error, host: link.hostLine)
                }
            }
        }
        isCheckingLink = true
    }

    /// From `signIn()` until it is done. The browser may be about to come back.
    private var isSigningIn: Bool {
        switch step {
        case .waiting: true
        case .checking: !isCheckingLink
        default: false
        }
    }

    /// Only an address, with a certificate the Mac trusts, needs no question: the person typed it.
    /// A link may come from any web page, and another server would replace the paired one.
    static func asksFirst(_ input: String, paired: ConnectLink?) -> Bool {
        paired != nil || ConnectLink.isLink(input)
    }

    /// The person compared the address and the fingerprint of the server in `confirm`, and they are
    /// right. `displayed` is that server: anything else is not what the person saw.
    public func trustServer(_ displayed: ConnectLink) {
        guard case .confirm(let link, _) = step, link == displayed else { return }
        pair(link)
    }

    private func pair(_ link: ConnectLink) {
        // A sign-in may still be stored for the new address, from a pairing whose preferences were
        // lost. It was given under another trust, so it is never sent under this one.
        leave(tellServer: true, andForget: link.server.origin)
        Pairing(link: link, deviceName: deviceName).save(to: preferences)
        server = link
        isCheckingLink = false
        linkProblem = nil
        step = .signIn(problem: nil)
    }

    /// Forgets the server and its pinned authority. The next step needs a new link.
    public func rePair() {
        // Nothing is sent to a server whose identity changed.
        if case .identityChanged = step, grant == nil {
            leave(tellServer: false)
        } else {
            leave(tellServer: true)
        }
        Pairing.forget(in: preferences)
        server = nil
        start(.link(problem: nil)) {}
    }

    /// Goes back from whatever is under way. A sign-in that is stored stays: `signIn` is no place to
    /// go back to while there is one, because signing in again replaces it.
    public func cancel() {
        guard let server else {
            start(.link(problem: nil)) {}
            return
        }
        switch step {
        case _ where grant != nil || isCheckingLink: resume()
        case .resuming: start(.offline(.other(Words.stopped(host: server.hostLine)))) {}
        case .offline, .identityChanged: break
        default: start(.signIn(problem: nil)) {}
        }
    }

    // MARK: Signing in

    /// Opens the browser, and waits up to ten minutes for it to come back.
    public func signIn() {
        guard case .signIn = step, let link = server else { return }
        let name = DeviceName.clean(deviceName)
        deviceName = name.isEmpty ? DeviceName.standard : name
        Pairing(link: link, deviceName: deviceName).save(to: preferences)
        start(.checking) { [self] in
            do {
                let server = ServerConnection(link)
                let metadata = try await discover(server, appVersion)
                let pkce = try PKCE()
                let listener = try await LoopbackListener(state: pkce.state, issuer: link.server)
                let url = try server.authorizeURL(
                    metadata, pkce: pkce, redirectURI: listener.redirectURI, deviceName: deviceName)
                try Task.checkCancellation()
                step = .waiting(authorizeURL: url)
                openURL(url)
                switch try await listener.callback(within: .seconds(600)) {
                case nil: step = .signIn(problem: .other(Words.browserTookTooLong))
                case .refused: step = .signIn(problem: .other(Words.refusedInBrowser))
                case .code(let code):
                    // One sign-in at a time: an earlier one that was still held ends here.
                    leave(tellServer: true)
                    _ = await ending?.value
                    try Task.checkCancellation()
                    // A task of its own: once the server has the code, this device is signed in there
                    // even if the person cancels, and has to be signed out again.
                    let tokens = try await Task {
                        try await server.exchange(
                            code: code, pkce: pkce, redirectURI: listener.redirectURI, at: metadata)
                    }.value
                    await signedIn(server, metadata, tokens)
                }
            } catch is CancellationError {
            } catch PurserError.signedOut where !Task.isCancelled {
                step = .signIn(problem: .other(Words.codeRefused))
            } catch {
                show(error, for: link) { .signIn(problem: $0) }
            }
        }
    }

    private func signedIn(
        _ server: ServerConnection, _ metadata: ServerMetadata, _ tokens: IssuedTokens
    ) async {
        let new = makeGrant(server, metadata, refreshToken: tokens.refreshToken)
        if Task.isCancelled {
            // Not stored and not held: there may be a newer sign-in by now.
            Task { _ = await new.revoke() }
            return
        }
        held = new
        await new.begin(with: tokens)
        if Task.isCancelled {
            // Whoever took it over also ends it.
            if held === new, grant == nil { leave(tellServer: true) }
            return
        }
        isNewSignIn = true
        grant = new
        step = .signedIn
    }

    /// Uses the stored sign-in. The app calls this once at launch.
    public func resume() {
        guard let link = server else {
            start(.link(problem: nil)) {}
            return
        }
        if grant != nil {
            start(.signedIn) {}
            return
        }
        start(.resuming) { [self] in
            do {
                _ = await ending?.value
                if held == nil, try await store.read(server: link.server.origin) == nil {
                    try Task.checkCancellation()
                    step = .signIn(problem: nil)
                    return
                }
                let server = ServerConnection(link)
                let metadata = try await discover(server, appVersion)
                try Task.checkCancellation()
                if held == nil, let token = try await store.read(server: link.server.origin) {
                    try Task.checkCancellation()
                    held = makeGrant(server, metadata, refreshToken: token)
                }
                // Proves the server still accepts this device.
                _ = try await held?.credential()
                try Task.checkCancellation()
                grant = held
                step = grant == nil ? .signIn(problem: nil) : .signedIn
            } catch is CancellationError {
            } catch let error as KeychainFailure where !Task.isCancelled {
                Log.keychain("read", error)
                step = .signIn(problem: .other(Words.keychainUnreadable))
            } catch PurserError.signedOut where !Task.isCancelled {
                signedOutByServer(link)
            } catch {
                show(error, for: link) { .offline($0) }
            }
        }
    }

    /// From `offline` and `identityChanged`.
    public func tryAgain() { resume() }

    /// Signs out here at once, then tells the server. Returns whether the server knows; when it
    /// does not, the device stays in its Signed-in devices.
    @discardableResult
    public func signOut() async -> Bool {
        guard server != nil else { return true }
        let leaving = held
        leave(tellServer: false)
        start(.signIn(problem: nil)) {}
        let wasOnlyStored = await ending?.value ?? false
        guard let leaving else { return !wasOnlyStored }
        return await leaving.revoke()
    }

    // MARK: Parts

    /// Shows a step and starts its work, in place of what was running.
    private func start(_ step: ConnectStep, _ body: @escaping @MainActor () async -> Void) {
        work?.cancel()
        isCheckingLink = false
        linkProblem = nil
        self.step = step
        work = Task { await body() }
    }

    private func makeGrant(
        _ server: ServerConnection, _ metadata: ServerMetadata, refreshToken: String
    ) -> Grant {
        let origin = server.link
        let box = GrantBox()
        let new = Grant(
            server: server, metadata: metadata, store: store, refreshToken: refreshToken,
            onEvent: { [weak self] event in
                Task { @MainActor in self?.grantChanged(event, of: box.grant, on: origin) }
            })
        box.grant = new
        return new
    }

    private func grantChanged(_ event: Grant.Event, of sender: Grant?, on link: ConnectLink) {
        if case .stored(let inMemoryOnly) = event, link == server {
            tokenIsMemoryOnly = inMemoryOnly
        }
        // While resuming, the work itself gets the error.
        guard let sender, sender === grant else { return }
        switch event {
        case .stored: break
        case .ended: signedOutByServer(link)
        case .identityChanged(let pinned, let presented):
            grant = nil
            start(.identityChanged(pinned: pinned, presented: presented)) {}
        }
    }

    private func signedOutByServer(_ link: ConnectLink) {
        held = nil
        grant = nil
        isNewSignIn = false
        start(.signIn(problem: .other(Words.signedOut(host: link.hostLine)))) {}
    }

    /// Drops the sign-in and deletes its token from this Mac, and any token stored for `other`.
    private func leave(tellServer: Bool, andForget other: String? = nil) {
        let origin = server?.server.origin
        let leaving = held
        held = nil
        grant = nil
        isNewSignIn = false
        tokenIsMemoryOnly = false
        let before = ending
        ending = Task { [store] in
            var wasOnlyStored = false
            if let leaving {
                await leaving.end()
            } else if let origin {
                // Never used since the launch, for example because the server was away.
                wasOnlyStored = await Self.forget(origin, in: store)
            }
            _ = await before?.value
            if let other { _ = await Self.forget(other, in: store) }
            return wasOnlyStored
        }
        if tellServer, let leaving {
            Task { [ending] in
                _ = await ending?.value
                _ = await leaving.revoke()
            }
        }
    }

    /// Returns whether there was a sign-in to forget. One that cannot be read counts.
    private static func forget(_ origin: String, in store: any SecretStore) async -> Bool {
        var wasStored = true
        do {
            wasStored = try await store.read(server: origin) != nil
        } catch {
            Log.keychain("read", error)
        }
        do {
            try await store.delete(server: origin)
        } catch {
            Log.keychain("deleted", error)
        }
        return wasStored
    }

    private func show(
        _ error: any Error, for link: ConnectLink, as step: (ConnectProblem) -> ConnectStep
    ) {
        if Task.isCancelled { return }
        if case PurserError.identityChanged(let pinned, let presented) = error {
            self.step = .identityChanged(pinned: pinned, presented: presented)
        } else {
            self.step = step(Words.problem(error, host: link.hostLine))
        }
    }
}

/// Lets a grant's events say which grant they are from without keeping it alive.
@MainActor private final class GrantBox {
    weak var grant: Grant?
}
