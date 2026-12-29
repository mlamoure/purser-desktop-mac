import Foundation
import Observation
import PurserAPI

/// What every window shares: the connection, the reads of the sign-in, and what the sidebar shows.
/// There is one for the life of the app.
@MainActor @Observable public final class AppSession {
    public enum Stage: Hashable, Sendable {
        /// Paired, and using the stored sign-in.
        case connecting
        /// Paired and signed in, but the server did not answer. A sentence says why.
        case offline(String)
        /// The person has to do something in the Connect window first.
        case signedOut
        case signedIn
    }

    public struct Person: Hashable, Sendable {
        public let email: String
        public let name: String?
        /// What the server lets this device do: `read`, `write`, `admin`.
        public let scopes: Set<String>

        /// Sees the settings that are an administrator's, and may change them.
        public var isAdministrator: Bool { scopes.contains("admin") }
        public var canWrite: Bool { scopes.contains("write") }
    }

    /// When the bank connections last brought anything.
    public enum BankSync: Hashable, Sendable {
        /// Not read yet, or there is no connection to say it of.
        case none
        case never
        case last(Date)
    }

    public let connect: ConnectFlow

    /// Nil while signed out, like `reads`.
    public private(set) var client: PurserClient?
    public private(set) var reads: Reads?
    /// Syncs the bank connections, for every window.
    public private(set) var sync: AccountSync?

    /// The open, visible accounts in the server's order.
    public private(set) var accounts: [AccountSummary] = []
    /// The same accounts as the sidebar shows them.
    public private(set) var groups: [GroupedAccounts] = []
    /// The accounts were read at least once, so an empty list means there are none.
    public private(set) var hasReadAccounts = false
    /// Why the last read of the accounts failed. What was read before still stands.
    public private(set) var accountsProblem: ErrorWords?
    /// Today in the household's time zone.
    public private(set) var today: LedgerDay?
    /// How to write values: the Mac's formats, on the household's clock.
    public private(set) var values = Values(
        locale: .autoupdatingCurrent, timeZone: .autoupdatingCurrent)
    public private(set) var person: Person?
    /// This server is a copy that was started without bank syncs and outbound calls.
    public private(set) var isInert = false
    /// The web's words for that, wherever it is said.
    public nonisolated static let inertWords =
        "This copy is inert: no bank syncs and no outbound calls"
    /// What needs attention, as the server counts it.
    public private(set) var attentionCount = 0
    public private(set) var bankSync = BankSync.none
    public private(set) var serverVersion: String?
    /// What the pages remember on this Mac: how their tables are arranged, for example. Those of a
    /// made-up household are kept apart, so that a test never writes over a person's.
    @ObservationIgnored public let preferences: UserDefaults
    static let syntheticPreferences = "io.github.mlamoure.Purser.Synthetic"
    /// The person's agent, for every window.
    @ObservationIgnored public private(set) lazy var agent = AgentStore(session: self)
    /// Setting up a new server, which comes before the main windows.
    @ObservationIgnored public private(set) lazy var setup = SetupModel(session: self)
    /// The imports that are being sent, also those of a window that was closed.
    @ObservationIgnored let imports = ImportRuns()
    /// An import is on its way, though its window may have closed.
    public var isImporting: Bool { imports.isRunning }

    @ObservationIgnored private var watches: [Watch] = []
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var grant: Grant?
    @ObservationIgnored let synthetic: SyntheticBackend?
    @ObservationIgnored private let syntheticAgent: String?

    /// `options` can start it on synthetic data or with a sign-in of a test, in a Debug build.
    public convenience init(
        options: LaunchOptions = .current, openURL: @escaping (URL) -> Void
    ) {
        #if DEBUG
            if options.synthetic || options.testLink != nil {
                self.init(options: options, appVersion: AppVersion.current, openURL: openURL)
                return
            }
            if options.testUnpaired { Pairing.forget(in: .standard) }
        #endif
        self.init(connect: ConnectFlow(store: KeychainStore(), openURL: openURL))
    }

    /// Over a synthetic household, for the gallery, whose benchmark is a release build. The app
    /// itself never makes one: nothing it is given at launch can ask for this.
    public convenience init(household: SyntheticBackend) {
        self.init(
            connect: ConnectFlow(store: MemoryStore(), openURL: { _ in }), synthetic: household)
    }

    init(
        connect: ConnectFlow, synthetic: SyntheticBackend? = nil, syntheticAgent: String? = nil,
        preferences: UserDefaults? = nil
    ) {
        self.connect = connect
        self.preferences =
            preferences
            ?? (synthetic == nil ? .standard : MemoryDefaults.named(Self.syntheticPreferences))
        self.synthetic = synthetic
        self.syntheticAgent = syntheticAgent
    }

    isolated deinit { following?.cancel() }

    public var stage: Stage {
        if reads != nil { return .signedIn }
        return switch connect.step {
        // The reads follow in a moment.
        case .resuming, .signedIn: .connecting
        case .offline(let problem): .offline(problem.sentence)
        default: .signedOut
        }
    }

    /// There is a sign-in, and no setup to finish first: the main windows can be open.
    public var isOpen: Bool { stage != .signedOut && !setup.holdsWindows }

    /// Uses the stored sign-in, and from then on follows whether there is one. Called once.
    public func start() {
        if let synthetic {
            begin(synthetic, socket: nil)
            synthetic.agent.play(syntheticAgent) { [weak self] in
                Task { @MainActor in self?.agent.readAgain() }
            }
            return
        }
        setup.follow()
        // Without this the first window would show the step before `resume`.
        connect.resume()
        following = Task { [weak self, connect] in
            for await grant in Observations({ connect.grant }) {
                guard let self else { return }
                if grant === self.grant { continue }
                self.grant = grant
                end()
                if let grant {
                    begin(grant, socket: LiveSocket(grant: grant))
                    setup.signedIn()
                }
            }
        }
    }

    public func account(_ id: String) -> AccountSummary? { accounts.first { $0.id == id } }

    /// The page's name for its window: an account goes by its own.
    public func title(of route: Route) -> String {
        if let account = route.account.flatMap(account) { return account.name }
        return route.title
    }

    // MARK: Reading

    private func begin(_ backend: any PurserBackend, socket: LiveSocket?) {
        let client = PurserClient(backend)
        let reads = Reads(backend: backend, socket: socket)
        self.client = client
        self.reads = reads
        sync = AccountSync(client: client, reads: reads)
        watches = [
            reads.watch(
                .get("/accounts", query: [("include_balances", "true")]),
                as: [Components.Schemas.AccountOut].self
            ) { [weak self] in self?.take(accounts: $0) },
            reads.watch(
                .get("/attention/summary"), as: Components.Schemas.AttentionSummaryOut.self
            ) { [weak self] in
                if let summary = try? $0.get() { self?.attentionCount = summary.counted }
            },
            reads.watch(.get("/connections"), as: [Components.Schemas.ConnectionOut].self) {
                [weak self] in
                if let connections = try? $0.get() { self?.bankSync = Self.sync(connections) }
            },
            reads.watch(.get("/clock"), as: Components.Schemas.ClockOut.self) { [weak self] in
                guard let self, let clock = try? $0.get() else { return }
                today = LedgerDay(clock.ledgerToday)
                if let zone = TimeZone(identifier: clock.timezone), zone != values.timeZone {
                    values = Values(locale: .autoupdatingCurrent, timeZone: zone)
                }
            },
            reads.watch(.get("/auth/me"), as: Me.self) { [weak self] in
                guard let self, let me = try? $0.get() else { return }
                person = me.person
                isInert = me.inert == true
                sync?.isInert = isInert
            },
        ]
        Task { [weak self] in await self?.readServerVersion() }
    }

    /// Asks again where an earlier answer did not come: About and Copy Logs need it.
    public func readServerVersion() async {
        guard serverVersion == nil, let client, let reads else { return }
        struct Health: Decodable { let version: String }
        let health = try? await client.get(.get("/healthz"), as: Health.self)
        // Signed out meanwhile, or signed in somewhere else.
        if reads === self.reads, let health { serverVersion = health.version }
    }

    func end() {
        setup.signedOut()
        watches = []
        sync?.stop()
        sync = nil
        reads?.stop()
        client = nil
        reads = nil
        accounts = []
        groups = []
        hasReadAccounts = false
        accountsProblem = nil
        today = nil
        person = nil
        isInert = false
        attentionCount = 0
        bankSync = .none
        serverVersion = nil
    }

    private func take(accounts result: Result<[Components.Schemas.AccountOut], PurserError>) {
        switch result {
        case .success(let list):
            accounts = list.compactMap(AccountSummary.init)
            groups = GroupedAccounts.list(accounts)
            hasReadAccounts = true
            accountsProblem = nil
        case .failure(let error):
            accountsProblem = ErrorWords(error)
        }
    }

    /// A connection that was removed keeps its row with the status `disabled`.
    static func sync(_ connections: [Components.Schemas.ConnectionOut]) -> BankSync {
        let live = connections.filter { $0.status != "disabled" }
        if live.isEmpty { return .none }
        return live.compactMap(\.lastFetchAt).max().map(BankSync.last) ?? .never
    }

    /// `GET /auth/me`, which the API describes only as an object.
    private struct Me: Decodable, Sendable {
        struct User: Decodable, Sendable {
            let email: String
            let displayName: String?

            private enum CodingKeys: String, CodingKey {
                case email
                case displayName = "display_name"
            }
        }
        /// None for a token that is nobody's.
        let user: User?
        let scopes: [String]
        /// An older server does not say.
        let inert: Bool?

        var person: Person? {
            user.map { Person(email: $0.email, name: $0.displayName, scopes: Set(scopes)) }
        }
    }
}

extension AppSession {
    /// The address this app is connected to, when the Mac's own authorities vouch for it. Nil where
    /// Purser's own certificate does: nothing then stands between the app and Purser.
    public var trustedOrigin: String? {
        guard let server = connect.server, server.trust == .system else { return nil }
        return server.server.origin
    }
}

extension AppSession.BankSync {
    /// The sidebar's line, in the web's words. Nil when there is nothing to say.
    public func words(_ values: Values, now: Date) -> String? {
        switch self {
        case .none: nil
        case .never: "Banks not synced yet"
        case .last(let moment): "Banks synced \(values.relative(moment, now: now))"
        }
    }
}

#if DEBUG
    extension AppSession {
        /// Paired with the options' link as if the person had confirmed it, or with nothing.
        /// Neither the person's own pairing nor the Keychain is touched, so it ends with the app.
        convenience init(
            options: LaunchOptions, appVersion: String, openURL: @escaping (URL) -> Void
        ) {
            let preferences = MemoryDefaults()
            let store = MemoryStore()
            if let text = options.testLink, let link = try? ConnectLink(parsing: text) {
                Pairing(link: link, deviceName: "Test Machine").save(to: preferences)
                if let token = options.testRefreshToken {
                    store.write(token, server: link.server.origin)
                }
            }
            self.init(
                connect: ConnectFlow(
                    store: store, openURL: openURL, preferences: preferences,
                    appVersion: appVersion),
                synthetic: options.synthetic
                    ? SyntheticBackend(rows: options.rows, scene: options.scene) : nil,
                syntheticAgent: options.syntheticAgent)
        }
    }
#endif
