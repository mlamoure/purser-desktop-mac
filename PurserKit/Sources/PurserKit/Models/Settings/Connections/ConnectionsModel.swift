import Foundation
import Observation

/// The Connections pane without a window: the bank connections with their banks and accounts, and
/// what each control sends.
@MainActor @Observable public final class ConnectionsModel {
    public private(set) var connections: [FeedConnection] = []
    /// The connections were read at least once, so an empty list means there are none.
    public private(set) var hasRead = false
    /// Why the connections could not be read. What was read before still stands.
    public private(set) var failure: ErrorWords?
    /// Nil for a member, and until it is read.
    public private(set) var config: ServerConfig?
    /// Nil where the server has Plaid switched off.
    public private(set) var plaid: PlaidStatus?
    /// Sees balances and may change what the banks feed.
    public let isAdministrator: Bool

    @ObservationIgnored let server: SettingsServer
    @ObservationIgnored private var watches: [String: Watch] = [:]
    @ObservationIgnored private var isPaused = false
    @ObservationIgnored private var answers: [JSONValue] = []
    @ObservationIgnored private var inventory: [JSONValue] = []
    @ObservationIgnored private var discovered: [String: [JSONValue]] = [:]
    /// By connection, why its balances and mappings could not be read.
    @ObservationIgnored private var unread: [String: ErrorWords] = [:]
    @ObservationIgnored private var accounts: [JSONValue] = []
    @ObservationIgnored private var names: [String: String] = [:]

    public convenience init?(session: AppSession) {
        guard let server = SettingsServer(session) else { return nil }
        self.init(server)
    }

    init(_ server: SettingsServer) {
        self.server = server
        isAdministrator = server.isAdministrator
        watch(
            "/connections", failed: { $0.failure = $1 },
            take: { model, answer in
                model.failure = nil
                model.answers = answer.elements
                model.hasRead = true
                model.watchDetails()
            })
        watch("/connections/inventory") { $0.inventory = $1.elements }
        watch(
            "/accounts",
            query: [
                ("include_hidden", "true"), ("include_closed", "true"),
                ("include_proposed_feed_start", "true"),
            ]
        ) { model, answer in
            model.accounts = answer.elements
            model.names = Dictionary(
                answer.elements.compactMap { account in
                    account.text("path").map { ($0, account.text("name") ?? "") }
                }, uniquingKeysWith: { first, _ in first })
        }
        if isAdministrator {
            watch("/config") { model, answer in
                model.config = ServerConfig(answer)
                model.watchPlaid()
            }
        }
    }

    public var values: Values { server.values }

    // MARK: Reading

    private func watch(
        _ path: String, query: [(String, String)] = [],
        failed: @escaping @MainActor (ConnectionsModel, ErrorWords) -> Void = { _, _ in },
        take: @escaping @MainActor (ConnectionsModel, JSONValue) -> Void
    ) {
        guard watches[path] == nil else { return }
        let watch = server.watch(path, query: query) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let answer):
                take(self, answer)
            case .failure(let error): failed(self, ErrorWords(error))
            }
            rebuild()
        }
        if isPaused { watch.pause() }
        watches[path] = watch
    }

    /// The balances are an administrator's, and there are none before the first sync.
    private func watchDetails() {
        guard isAdministrator else { return }
        for connection in answers {
            guard let id = connection.text("id"), connection.text("status") != "disabled",
                connection.text("last_fetch_at") != nil
            else { continue }
            watch(
                "/connections/\(id)/discovered",
                // Balances that were read before still stand.
                failed: { if $0.discovered[id] == nil { $0.unread[id] = $1 } },
                take: {
                    $0.unread[id] = nil
                    $0.discovered[id] = $1.elements
                })
        }
    }

    private func watchPlaid() {
        if config?.hasPlaid == true {
            watch("/plaid") { $0.plaid = PlaidStatus($1) }
        } else {
            watches["/plaid"] = nil
            plaid = nil
        }
    }

    private func rebuild() {
        let new = FeedConnection.list(
            answers, inventory: inventory, discovered: discovered, unread: unread)
        if new != connections { connections = new }
    }

    /// Nobody looks at the pane.
    public func pause() {
        isPaused = true
        for watch in watches.values { watch.pause() }
    }

    public func resume() {
        isPaused = false
        for watch in watches.values { watch.resume() }
    }

    // MARK: Words

    /// The name of the Purser account a bank account feeds.
    public func name(of account: FeedAccount) -> String? {
        account.path.map { known($0) ?? account.mappedName ?? Self.leaf($0) }
    }

    /// The name of the Purser account at a path.
    public func name(at path: String) -> String { known(path) ?? Self.leaf(path) }

    private func known(_ path: String) -> String? {
        names[path].flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func leaf(_ path: String) -> String {
        PathNames([(path: String, name: String)]()).name(path)
    }

    /// The Purser accounts a connection feeds.
    public func accounts(fedBy connection: FeedConnection) -> [String] {
        accounts.filter {
            $0.text("connection_id") == connection.id && $0.text("closed_at") == nil
        }.compactMap { $0.text("name") }.sorted()
    }

    /// The account that already brings what looks like the same thing: the same name, number and
    /// currency through another login.
    func twin(of account: FeedAccount, in connection: FeedConnection) -> String? {
        guard account.isWaiting, let details = account.details, let name = details.text("name")
        else { return nil }
        return connection.accounts.first {
            $0.mappedID != nil && $0.details?.text("name") == name && $0.mask == account.mask
                && $0.currency == account.currency
        }.flatMap(self.name)
    }

    /// What there is to know of one bank account beyond its line, a sentence each.
    public func notes(on account: FeedAccount, in connection: FeedConnection) -> [String] {
        var notes: [String] = []
        if let twin = twin(of: account, in: connection) {
            notes.append(
                "Looks like a duplicate of \(twin), delivered through another bank login. Ignore "
                    + "it unless it is a different account.")
        }
        if account.isAmbiguous {
            notes.append("Two bank logins send this account id, so it is not imported.")
        }
        if let issue = account.issue {
            notes.append(
                [issue.code, issue.message].filter { !$0.isEmpty }.joined(separator: ": "))
        }
        if let cash = account.cashDifference {
            notes.append(
                "Plaid's cash and the balance less holdings differ by "
                    + "\(values.money(cash, currency: account.currency)); no cash adjustment was "
                    + "made.")
        }
        if account.isUnvested {
            notes.append(
                "Holdings count only vested units, so this reads below the broker's balance; no "
                    + "cash adjustment was made.")
        }
        if account.isWaiting, isAdministrator, notes.isEmpty {
            notes.append(
                "Map links it to a new or existing Purser account and imports its already-fetched "
                    + "transactions. Ignore is for a duplicate, or an account that does not belong "
                    + "in this ledger; it can be tracked again later.")
        }
        return notes
    }

    /// The mapped accounts whose balance is compared with the bank's.
    public func compared(_ connection: FeedConnection) -> [FeedAccount] {
        connection.accounts.filter { $0.ledgerBalance != nil && $0.mappedID != nil }
    }

    // MARK: Changing

    private func path(_ connection: FeedConnection, _ step: String) -> String {
        "/connections/\(connection.id)/\(step)"
    }

    public func setIgnored(
        _ isIgnored: Bool, _ account: FeedAccount, in connection: FeedConnection
    ) async throws {
        guard let id = account.externalID else { return }
        try await server.write(
            .json(
                "POST", path(connection, "ignore"),
                ["external_id": .string(id), "ignored": .bool(isIgnored)]))
    }

    public func mapping(_ account: FeedAccount) -> AccountMapping? {
        AccountMapping(account, accounts: accounts)
    }

    public func map(_ mapping: AccountMapping, in connection: FeedConnection) async throws {
        try await server.write(.json("POST", path(connection, "map"), mapping.body))
    }

    public func add(setupToken: String) async throws {
        let token = setupToken.cleaned
        try await server.hiding([token]) {
            try await server.write(.json("POST", "/connections", ["setup_token": .string(token)]))
        }
    }

    /// Returns what is left to know: the accounts that are manual now.
    public func remove(_ connection: FeedConnection) async throws -> String {
        let answer = try await server.write(
            .json("POST", path(connection, "remove"), ["confirm": true]))
        return FeedWords.removed(
            answer.texts("unmapped_accounts").map { names[$0] ?? Self.leaf($0) })
    }

    public func fetchOlder(_ connection: FeedConnection) async throws -> String {
        let answer = try await server.write(
            .json("POST", path(connection, "backfill"), ["windows": 8]))
        return FeedWords.olderHistory(answer, values)
    }

    /// A Purser account that a range can be fetched for alone.
    public struct FetchTarget: Identifiable, Hashable, Sendable {
        /// Its path, which is how the server names it here.
        public let id: String
        public let name: String
    }

    /// The accounts the connection feeds now, by name.
    public func fetchTargets(_ connection: FeedConnection) -> [FetchTarget] {
        let paths = Set(connection.accounts.filter(\.isConnected).compactMap(\.path))
        return paths.map { FetchTarget(id: $0, name: name(at: $0)) }
            .sorted {
                let order = $0.name.localizedStandardCompare($1.name)
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            }
    }

    /// `accounts` are the paths of the ones to fetch for. None means all.
    public func fetch(
        from start: LedgerDay, to end: LedgerDay, accounts: Set<String> = [],
        _ connection: FeedConnection
    ) async throws -> String {
        var body: [String: JSONValue] = ["start": .string(start.iso), "end": .string(end.iso)]
        if !accounts.isEmpty { body["accounts"] = .array(accounts.sorted().map { .string($0) }) }
        let answer = try await server.write(
            .json("POST", path(connection, "refetch"), .object(body)))
        return FeedWords.range(answer, values)
    }

    public func setBasis(_ basis: BalanceBasis?, of account: FeedAccount) async throws {
        guard let id = account.mappedID else { return }
        try await server.write(
            .json(
                "PATCH", "/accounts/\(id)",
                ["drift_basis_override": basis.map { .string($0.rawValue) } ?? .null]))
    }

    public func save(_ schedule: SyncTimes) async throws {
        try await save(["sync_schedule": schedule.body])
    }

    public func save(staleDays: Int) async throws {
        try await save(["feed_stale_days": .number(Decimal(staleDays))])
    }

    private func save(_ changes: JSONValue) async throws {
        // The answer is the settings as they are now, so the controls need no second read.
        config = ServerConfig(try await server.write(ServerConfig.change(changes)))
    }

    // MARK: Plaid

    public func savePlaid(clientID: String, secret: String, environment: String) async throws {
        let (clientID, secret) = (clientID.cleaned, secret.cleaned)
        plaid = PlaidStatus(
            try await server.hiding([clientID, secret]) {
                try await server.write(
                    .json(
                        "PUT", "/plaid/keys",
                        [
                            "client_id": .string(clientID), "secret": .string(secret),
                            "environment": .string(environment),
                        ]))
            })
    }

    public func testPlaid() async throws -> TestResult {
        let answer = try await server.ask(APIRequest(method: "POST", path: "/plaid/keys/test"))
        return TestResult(isGood: answer.flag("ok"), words: PlaidStatus.test(answer, values))
    }

    public func removePlaidKeys() async throws {
        plaid = PlaidStatus(
            try await server.write(APIRequest(method: "DELETE", path: "/plaid/keys")))
    }

    public func remove(_ item: PlaidStatus.Item) async throws -> String {
        let answer = try await server.write(
            .json("POST", "/plaid/connections/\(item.id)/remove", ["confirm": true]))
        return PlaidStatus.removed(answer, name: item.name)
    }

    /// Starts a new link, or the repair of one, and gives the page to open.
    public func startLink(repairing connection: String? = nil) async throws -> PlaidVisit {
        let body: JSONValue =
            connection.map { ["purpose": "repair", "connection_id": .string($0)] }
            ?? ["purpose": "new", "confirm": true]
        return PlaidVisit(try await server.write(.json("POST", "/plaid/links", body)))
    }

    /// Asks the server whether the person is done on Plaid's page.
    public func check(link id: String) async throws -> PlaidVisit {
        let visit = PlaidVisit(
            try await server.ask(APIRequest(method: "POST", path: "/plaid/links/\(id)/poll")))
        if !visit.session.isWaiting { server.reads.refreshAll() }
        return visit
    }
}

/// A link's state, with the address of Plaid's page while there is one.
public struct PlaidVisit: Sendable, Redacted {
    public let session: PlaidSession
    public let page: URL?

    init(_ answer: JSONValue) {
        self.init(PlaidSession(answer), PlaidSession.page(answer))
    }

    private init(_ session: PlaidSession, _ page: URL?) {
        self.session = session
        self.page = page
    }

    /// The same with the page an earlier answer named.
    public func opening(_ page: URL?) -> PlaidVisit { PlaidVisit(session, page) }
}
