import Foundation
import Observation
import PurserAPI

/// A bank connection, as far as a sync is concerned.
public struct BankConnection: Hashable, Sendable, Identifiable {
    public let id: String
    /// The service's code, such as `simplefin`.
    public let provider: String
    /// A removed connection stays in the server's list. No sync reaches it.
    public let isRemoved: Bool
    public let lastSynced: LastSynced
    /// When the service takes another request, once the day's are used.
    public let nextRequest: Date?

    public init(
        id: String, provider: String, isRemoved: Bool = false, lastSynced: LastSynced = .never,
        nextRequest: Date? = nil
    ) {
        self.id = id
        self.provider = provider
        self.isRemoved = isRemoved
        self.lastSynced = lastSynced
        self.nextRequest = nextRequest
    }

    init(_ connection: Components.Schemas.HealthOut) {
        self.init(
            id: connection.id, provider: connection.provider,
            isRemoved: connection.status == "disabled",
            lastSynced: connection.lastFetchAt.map(LastSynced.at) ?? .never,
            nextRequest: connection.nextFetchAt)
    }
}

/// The one way to ask the banks for what is new, for every window: Sync Now, Sync All Accounts, and
/// what a page offers. One sync runs at a time, and its result goes to the window that asked.
@MainActor @Observable public final class AccountSync {
    public enum Target: Hashable, Sendable {
        /// Every connection that was not removed.
        case every
        /// The connection that feeds an account. The result is about that account.
        case account(String, connection: String)
    }

    public private(set) var connections: [BankConnection] = []
    /// The connections were read at least once.
    public private(set) var hasReadConnections = false
    /// The server is an inert copy, which asks no bank.
    public internal(set) var isInert = false
    /// What is being synced now.
    public private(set) var current: Target?
    public var isSyncing: Bool { current != nil }
    /// The window that asked for the sync that runs.
    public private(set) var asker: ObjectIdentifier?
    /// How the last sync of each window ended.
    public private(set) var results: [ObjectIdentifier: SyncResult] = [:]

    @ObservationIgnored private let client: PurserClient
    @ObservationIgnored private let refresh: @MainActor () -> Void
    @ObservationIgnored private let clock: any Clock<Duration>
    @ObservationIgnored private var watch: Watch?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var later: Task<Void, Never>?

    convenience init(client: PurserClient, reads: Reads) {
        self.init(client: client, clock: .continuous) { [weak reads] in reads?.refreshAll() }
        watch = reads.watch(.get("/connections"), as: [Components.Schemas.HealthOut].self) {
            [weak self] in
            if let connections = try? $0.get() { self?.take(connections.map(BankConnection.init)) }
        }
    }

    /// For tests: a clock, and what reading everything again does.
    init(
        client: PurserClient, clock: any Clock<Duration>, refresh: @escaping @MainActor () -> Void
    ) {
        self.client = client
        self.clock = clock
        self.refresh = refresh
    }

    func take(_ connections: [BankConnection]) {
        self.connections = connections
        hasReadConnections = true
    }

    /// When an account's bank was last asked. Nil without a bank, or while that is not known.
    public func lastSynced(_ account: ListedAccount) -> LastSynced? {
        connections.first { $0.id == account.summary.connection }?.lastSynced
    }

    // MARK: Whether

    /// The connections a sync would reach. None when there is nothing to sync.
    public func reached(by target: Target) -> [BankConnection] {
        connections.filter { connection in
            switch target {
            case .every: !connection.isRemoved
            case .account(_, let id): !connection.isRemoved && connection.id == id
            }
        }
    }

    public func canStart(_ target: Target, now: Date = .now) -> Bool {
        let reached = reached(by: target)
        return !isInert && !isSyncing && !reached.isEmpty
            && Self.nextRequest(reached, now: now) == nil
    }

    /// Why no sync can start: the server is an inert copy, or every connection it would reach has
    /// used the day's requests.
    public func limit(_ target: Target, _ values: Values, now: Date = .now) -> String? {
        if isInert { return AppSession.inertWords }
        return Self.nextRequest(reached(by: target), now: now).map {
            "Today's requests are used. Next request available \(values.time($0, now: now))."
        }
    }

    /// The first moment a request is possible again. Nil while any connection has one left.
    static func nextRequest(_ connections: [BankConnection], now: Date) -> Date? {
        let moments = connections.compactMap(\.nextRequest).filter { $0 > now }
        return moments.count == connections.count ? moments.min() : nil
    }

    // MARK: Syncing

    /// Starts a sync, unless one runs or none is possible: then nothing is sent.
    public func start(_ target: Target, from window: ObjectIdentifier? = nil) {
        guard canStart(target) else { return }
        current = target
        asker = window
        if let window { results[window] = nil }
        let connection = reached(by: target).first
        running = Task { [weak self, client] in
            let result: SyncResult
            do {
                let entries = try await Self.send(target, connection, client)
                let account: String? = if case .account(let id, _) = target { id } else { nil }
                result = .entries(entries, account: account)
            } catch {
                result = .failed(ErrorWords(error))
            }
            // Signed out meanwhile.
            if Task.isCancelled { return }
            self?.finish(result)
        }
    }

    private static func send(
        _ target: Target, _ connection: BankConnection?, _ client: PurserClient
    ) async throws -> [SyncEntry] {
        if case .account = target, let connection {
            let answer = try await client.call {
                try await $0.triggerSync(path: .init(connectionId: connection.id)).ok.body.json
            }
            return [SyncEntry(answer, of: connection)]
        }
        return try await client.call { try await $0.syncEveryConnection().ok.body.json }
            .map(SyncEntry.init)
    }

    private func finish(_ result: SyncResult) {
        current = nil
        if let asker { results[asker] = result }
        asker = nil
        refresh()
        if case .entries(let entries, _) = result, entries.contains(where: \.broughtRows) {
            refreshLater()
        }
    }

    /// The server answers once the rows are in; matching and categorizing them follows. So what the
    /// pages show is read again after 30 seconds, 2 minutes and 5 minutes. A sync that brought
    /// nothing leaves an earlier one's to come.
    private func refreshLater() {
        later?.cancel()
        later = Task { [weak self, clock] in
            for wait in [30, 90, 180] {
                try? await clock.sleep(for: .seconds(wait))
                if Task.isCancelled { return }
                self?.refresh()
            }
        }
    }

    /// The window shows something else now, or is closed.
    public func clearResult(of window: ObjectIdentifier) {
        if results[window] != nil { results[window] = nil }
    }

    /// The window is closed, so nobody waits for its result.
    public func forget(_ window: ObjectIdentifier) {
        clearResult(of: window)
        if asker == window { asker = nil }
    }

    /// Ends everything at sign-out, also the reads that were still to come.
    func stop() {
        running?.cancel()
        later?.cancel()
        watch?.cancel()
        watch = nil
        current = nil
        asker = nil
        results = [:]
    }
}
