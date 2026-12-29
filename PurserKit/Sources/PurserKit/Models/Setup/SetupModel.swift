import Foundation
import Observation

/// Setting up a new server: whether it needs that, the step the person is at, and what each step
/// sends. The main windows wait until it is done.
///
///     new ─▶ (admin) ─▶ the browser sign-in ─▶ key ─▶ feed ─▶ map ─▶ history ─▶ agent ─▶ done
///
/// It never holds a password, a code, the key or a token: those are the views', for as long as
/// their step shows.
@MainActor @Observable public final class SetupModel {
    public enum Step: Int, CaseIterable, Hashable, Sendable, Identifiable {
        case admin, key, feed, map, history, agent

        public var id: Int { rawValue }
        /// Its place among the steps, from 1.
        public var number: Int { rawValue + 1 }

        /// Its name among the steps.
        public var name: String {
            switch self {
            case .admin: "Create admin"
            case .key: "Record encryption key"
            case .feed: "Connect bank feed"
            case .map: "Map accounts"
            case .history: "Import history"
            case .agent: "Connect agent"
            }
        }

        /// Its heading.
        public var title: String {
            switch self {
            case .admin: "Create the admin account"
            case .key: "Record your encryption key"
            case .feed: "Connect your bank feed"
            case .map: "Map discovered accounts"
            case .history: "Import history (optional)"
            case .agent: "Connect your AI agent"
            }
        }
    }

    /// What the paired server says of itself before anyone signs in.
    public enum Server: Hashable, Sendable {
        case unknown, asking
        /// It has no administrator.
        case new
        case ready
        /// It did not say. Signing in is still possible.
        case unanswered
    }

    /// The bank feed of the setup.
    public enum Feed: Hashable, Sendable {
        case none
        /// The setup token was taken, which works once, and the first fetch has not succeeded.
        case unfetched(connection: String)
        case fetched
    }

    enum Phase { case undecided, running, over }

    public internal(set) var server = Server.unknown
    /// The server's help page for a forgotten password.
    public private(set) var passwordHelp: URL?
    /// What the sign-in page says: how the last step before it went, a sentence each.
    public private(set) var notices: [String] = []
    /// The step, once the administrator is signed in.
    public internal(set) var step: Step?
    /// Why it is not known where the setup stands.
    public private(set) var problem: ErrorWords?
    public private(set) var feed = Feed.none
    /// The bank accounts, to map them.
    public internal(set) var accounts: ConnectionsModel?

    /// The Import window was opened from the setup.
    public var hasImported = false

    var phase = Phase.undecided
    /// The setup this Mac began. It is kept over a quit.
    private var mark: SetupMark?

    @ObservationIgnored private unowned let session: AppSession
    @ObservationIgnored private let connect: ConnectFlow
    @ObservationIgnored private let preferences: UserDefaults
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var deciding: Task<Void, Never>?
    /// The server that `server` is about.
    @ObservationIgnored private var asked: ConnectLink?
    /// The server that did not confirm whether it made the administrator.
    @ObservationIgnored private var lostAnswer: ConnectLink?

    init(session: AppSession) {
        self.session = session
        connect = session.connect
        preferences = session.preferences
        mark = SetupMark.load(from: preferences)
    }

    isolated deinit {
        following?.cancel()
        asking?.cancel()
        deciding?.cancel()
    }

    private var origin: String? { connect.server?.server.origin }
    private var isMarked: Bool { mark != nil && mark?.server == origin }

    /// The person is setting the server up, also while the browser signs them in.
    public var isSettingUp: Bool {
        switch phase {
        case .running: true
        case .undecided: server == .new || isMarked
        case .over: false
        }
    }

    /// Signed in, and the main windows wait: the setup is not done, or it is not known yet.
    public var holdsWindows: Bool {
        guard origin != nil else { return false }
        return switch phase {
        case .running: true
        case .undecided: connect.isNewSignIn || isMarked
        case .over: false
        }
    }

    // MARK: Before the sign-in

    /// Asks each server the person is about to sign in to whether it is new.
    func follow() {
        following = Task { [weak self, connect] in
            let places = Observations { () -> ConnectLink? in
                if case .signIn = connect.step { connect.server } else { nil }
            }
            for await place in places {
                guard let self else { return }
                if let place { look(at: place) }
            }
        }
    }

    private func look(at link: ConnectLink) {
        turn(to: link)
        if server == .unknown || server == .unanswered { ask() }
    }

    /// What is known of another server is not of this one.
    private func turn(to link: ConnectLink) {
        guard asked != link else { return }
        asked = link
        (server, passwordHelp, notices) = (.unknown, nil, [])
    }

    /// Reads the help page for a forgotten password, for somebody who is signed in: before a
    /// sign-in it is there already.
    public func readPasswordHelp() async {
        guard let link = connect.server else { return }
        turn(to: link)
        guard passwordHelp == nil else { return }
        let page = try? await ServerConnection(link).passwordHelp()
        if link == connect.server, let page { passwordHelp = page }
    }

    /// Asks whether the server needs setup.
    public func ask() {
        guard let link = connect.server else { return }
        asking?.cancel()
        server = .asking
        asking = Task {
            let connection = ServerConnection(link)
            async let help = try? connection.passwordHelp()
            let answer: Server
            do {
                answer = try await connection.needsSetup() ? .new : .ready
            } catch {
                answer = .unanswered
            }
            guard !Task.isCancelled, link == connect.server else { return }
            server = answer
            let page = await help
            if !Task.isCancelled, link == connect.server { passwordHelp = page }
        }
    }

    /// Creates the administrator. Afterwards the person signs in through the browser; returns
    /// whether there is a new account to do that with.
    public func createAdministrator(_ draft: AdministratorDraft) async throws -> Bool {
        guard draft.hint == nil, let link = connect.server else { return false }
        notices = []
        do {
            // A task of its own: the temporary session is ended even if the window closes.
            let created = try await Task {
                try await ServerConnection(link).createAdministrator(draft)
            }.value
            guard link == connect.server else { return false }
            asking?.cancel()
            server = .ready
            switch created {
            case .alreadySetUp:
                notices = lostAnswer == link ? Self.maybeCreated : [SetupWords.alreadySetUp]
                return false
            case .new(let sessionEnded):
                notices = [SetupWords.created] + (sessionEnded ? [] : [SetupWords.sessionLeft])
                keep(SetupMark(server: link.server.origin))
                return true
            }
        } catch {
            // The account may exist although the answer was lost, also when a later try is refused.
            if error as? SettingsProblem == SettingsProblem(SetupWords.setupLost) {
                lostAnswer = link
            }
            if (try? await ServerConnection(link).needsSetup()) == false, link == connect.server {
                server = .ready
                notices = lostAnswer == link ? Self.maybeCreated : [SetupWords.alreadySetUp]
                return false
            }
            throw error
        }
    }

    private static let maybeCreated = [SetupWords.maybeCreated, SetupWords.sessionLeft]

    /// Sets a password with a one-time code. The person signs in with it afterwards. Returns
    /// whether it is the password of whoever is signed in here: the server has ended that sign-in.
    @discardableResult public func setPassword(_ reset: PasswordReset) async throws -> Bool {
        guard reset.hint == nil, let link = connect.server else { return false }
        let person = session.person?.email.cleaned.lowercased()
        let isTheirs = person == reset.email.cleaned.lowercased()
        let sessionEnded = try await Task {
            try await ServerConnection(link).setPassword(reset)
        }.value
        guard link == connect.server else { return false }
        // Another person's sign-in here goes on, and nobody is to sign in now.
        if session.stage == .signedIn, !isTheirs { return false }
        turn(to: link)
        notices = [SetupWords.resetDone] + (sessionEnded ? [] : [SetupWords.sessionLeft])
        return session.stage == .signedIn
    }

    // MARK: After the sign-in

    /// The app has a sign-in. Only a new one, or a setup this Mac began, can lead back into the
    /// steps: a start with a stored sign-in opens the main windows without a question.
    func signedIn() {
        guard phase == .undecided else { return }
        guard holdsWindows, let client = session.client else {
            phase = .over
            return
        }
        notices = []
        let isMarked = isMarked
        deciding = Task { await decide(client, isMarked: isMarked) }
        if !isMarked {
            // A server that is slow must not keep the person from their books.
            Task { [weak self, deciding] in
                try? await Task.sleep(for: .seconds(10))
                guard let self, deciding == self.deciding, phase == .undecided else { return }
                deciding?.cancel()
                end()
            }
        }
    }

    func signedOut() {
        deciding?.cancel()
        deciding = nil
        phase = .undecided
        (step, problem, feed, accounts, hasImported) = (nil, nil, .none, nil, false)
    }

    private func decide(_ client: PurserClient, isMarked: Bool) async {
        do {
            // Only an administrator can finish it. The mark waits for one.
            let me = try await client.get(.get("/auth/me"), as: JSONValue.self)
            if !me.texts("scopes").contains("admin") { return end() }
            if !isMarked, try await !isUntouched(client) { return end() }
            if Task.isCancelled { return }
            if !isMarked, let origin { keep(SetupMark(server: origin)) }
            try await resume(client)
        } catch {
            if Task.isCancelled { return }
            guard isMarked else { return end() }
            problem = ErrorWords(error)
            phase = .running
        }
    }

    /// A setup that was begun elsewhere and left: nobody recorded the key, and there is no account.
    private func isUntouched(_ client: PurserClient) async throws -> Bool {
        let config = try await client.get(.get("/config"), as: SetupSteps.Config.self)
        if config.encryption.keyAcknowledgedAt != nil { return false }
        let query = [("include_hidden", "true"), ("include_closed", "true")]
        return try await client.get(.get("/accounts", query: query), as: JSONValue.self)
            .elements.isEmpty
    }

    /// Finds the first step that is neither done nor passed over.
    private func resume(_ client: PurserClient) async throws {
        let next = try await firstOpen(client)
        if Task.isCancelled { return }
        problem = nil
        guard let next else { return finish() }
        if accounts == nil {
            accounts = SettingsServer(session).map { server in
                var server = server
                // The session may not have read yet who it is.
                (server.isAdministrator, server.canWrite) = (true, true)
                return ConnectionsModel(server)
            }
        }
        step = next
        phase = .running
    }

    private func firstOpen(_ client: PurserClient) async throws -> Step? {
        let passed = mark?.passed ?? []
        let config = try await client.get(.get("/config"), as: SetupSteps.Config.self)
        let connections = try await client.get(.get("/connections"), as: JSONValue.self).elements
            .filter { $0.text("status") != "disabled" }
        let fetched = connections.filter { $0.text("last_fetch_at") != nil }.compactMap {
            $0.text("id")
        }
        feed =
            !fetched.isEmpty
            ? .fetched
            : connections.first?.text("id").map { .unfetched(connection: $0) } ?? .none
        if config.encryption.keyAcknowledgedAt == nil { return .key }
        if feed != .fetched, !passed.contains(.feed) { return .feed }
        if !passed.contains(.map) {
            for id in fetched {
                let accounts = try await client.get(
                    .get("/connections/\(id)/discovered"), as: [SetupSteps.BankAccount].self)
                if accounts.contains(where: { $0.mappedAccountID == nil && $0.ignored != true }) {
                    return .map
                }
            }
        }
        if !passed.contains(.history) { return .history }
        let tokens = try await client.get(.get("/tokens"), as: [SetupSteps.Token].self)
        return tokens.contains { $0.kind == "api" } ? nil : .agent
    }

    /// After `problem`.
    public func tryAgain() {
        guard phase == .running, problem != nil, let client = session.client else { return }
        deciding?.cancel()
        deciding = Task { await decide(client, isMarked: true) }
    }

    // MARK: The steps

    /// The key that has to be recorded. Nil when somebody has done that, and the setup goes on.
    public func readKey() async throws -> EncryptionKey? {
        let key = try await SecurityModel(session: session).readKey()
        if key == nil, step == .key { step = .feed }
        return key
    }

    public func confirmKeyStored() async throws {
        try await SecurityModel(session: session).confirmKeyStored()
        if step == .key { step = .feed }
    }

    /// Trades the setup token, which works once, and fetches the accounts.
    public func connectFeed(setupToken: String) async throws {
        guard feed == .none, let server = SettingsServer(session) else { return }
        let token = setupToken.cleaned
        let answer = try await server.hiding([token]) {
            try await server.write(.json("POST", "/connections", ["setup_token": .string(token)]))
        }
        guard let id = answer.text("id") else { throw PurserError.unreadable("no connection id") }
        feed = .unfetched(connection: id)
        try await fetchFeed()
    }

    /// The first fetch, also when it is tried again: the setup token is spent.
    public func fetchFeed() async throws {
        guard case .unfetched(let id) = feed, let server = SettingsServer(session) else { return }
        try await server.write(APIRequest(method: "POST", path: "/connections/\(id)/sync"))
        feed = .fetched
        if step == .feed { step = .map }
    }

    /// The person went past a step and did nothing in it.
    public func hasSkipped(_ step: Step) -> Bool {
        switch step {
        case .admin, .key: false
        case .feed: feed != .fetched
        case .map:
            accounts?.connections.flatMap(\.accounts).contains { $0.mappedID != nil } != true
        case .history: !hasImported
        case .agent: true
        }
    }

    public var canGoBack: Bool {
        switch step {
        case .map, .history, .agent: true
        default: false
        }
    }

    /// The key is shown once, so nothing leads back to it.
    public func goBack() {
        step =
            switch step {
            case .agent: .history
            case .history where feed == .fetched: .map
            case .history, .map: .feed
            default: step
            }
    }

    /// Continue, and Skip for Now. After the last step the main windows open.
    public func goOn() {
        guard let step, step != .admin, step != .key else { return }
        if var mark {
            mark.passed.insert(step)
            keep(mark)
        }
        switch step {
        case .feed: self.step = feed == .fetched ? .map : .history
        case .map: self.step = .history
        case .history: self.step = .agent
        default: finish()
        }
    }

    private func finish() {
        keep(nil)
        end()
    }

    private func end() {
        phase = .over
        (step, problem, feed, accounts, hasImported) = (nil, nil, .none, nil, false)
    }

    private func keep(_ mark: SetupMark?) {
        self.mark = mark
        SetupMark.save(mark, to: preferences)
    }
}

/// That this Mac began to set a server up, and the steps the person went past. It holds no secret.
struct SetupMark: Hashable {
    let server: String
    var passed: Set<SetupModel.Step> = []

    private static let key = "SetupInProgress"

    static func load(from preferences: UserDefaults) -> SetupMark? {
        guard let stored = preferences.dictionary(forKey: key),
            let server = stored["server"] as? String
        else { return nil }
        let passed = (stored["passed"] as? [Int] ?? []).compactMap(SetupModel.Step.init)
        return SetupMark(server: server, passed: Set(passed))
    }

    static func save(_ mark: SetupMark?, to preferences: UserDefaults) {
        guard let mark else { return preferences.removeObject(forKey: key) }
        preferences.set(
            ["server": mark.server, "passed": mark.passed.map(\.rawValue).sorted()]
                as [String: Any],
            forKey: key)
    }
}
