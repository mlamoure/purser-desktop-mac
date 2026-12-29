import Foundation
import Observation
import PurserAPI

/// The accounts and categories by name, for rows of any account: each row is written as its own
/// account's register writes it, in that account's currency.
@MainActor @Observable public final class RowAccounts {
    /// Every account but the virtual ones, by name, hidden and closed ones too.
    public private(set) var accounts: [Components.Schemas.AccountOut] = []
    public private(set) var categories: [Components.Schemas.AccountOut] = []
    public private(set) var names = PathNames([(path: String, name: String)]())
    /// Both lists were read, or could not be: rows can be written.
    public private(set) var isReady = false

    /// The names, the day or the formats changed, so every row is written differently.
    @ObservationIgnored var onChange: ((_ isFirst: Bool) -> Void)?

    @ObservationIgnored private let session: AppSession
    @ObservationIgnored private let reads: Reads
    @ObservationIgnored private var watches: [Watch] = []
    @ObservationIgnored private var hasRead: Set<String> = []
    @ObservationIgnored private var byPath: [String: Components.Schemas.AccountOut] = [:]
    @ObservationIgnored private var contexts: [String: RegisterContext] = [:]
    @ObservationIgnored private var following: Task<Void, Never>?

    init(session: AppSession, reads: Reads) {
        self.session = session
        self.reads = reads
    }

    isolated deinit { following?.cancel() }

    func start() {
        guard watches.isEmpty else { return }
        typealias Account = Components.Schemas.AccountOut
        watches = [
            reads.watch(.get("/categories"), as: [Account].self) { [weak self] in
                self?.take($0, "categories") { $0.categories = $1 }
            },
            reads.watch(
                .get(
                    "/accounts", query: [("include_hidden", "true"), ("include_closed", "true")]),
                as: [Account].self
            ) { [weak self] in
                self?.take($0, "accounts") { mine, accounts in
                    mine.accounts = accounts.filter { !$0.isVirtual }.sorted {
                        $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    }
                }
            },
        ]
        following = Task { [weak self, session] in
            struct Seen: Equatable, Sendable {
                let today: LedgerDay?
                let zone: TimeZone
            }
            var seen: Seen?
            for await now in Observations({
                Seen(today: session.today, zone: session.values.timeZone)
            }) {
                defer { seen = now }
                if seen != nil, seen != now { self?.changed() }
            }
        }
    }

    func pause() { for watch in watches { watch.pause() } }
    func resume() { for watch in watches { watch.resume() } }

    private func take(
        _ result: Result<[Components.Schemas.AccountOut], PurserError>, _ list: String,
        _ put: (RowAccounts, [Components.Schemas.AccountOut]) -> Void
    ) {
        // Without the names a path still shows its last part.
        if let read = try? result.get() { put(self, read) }
        hasRead.insert(list)
        changed()
    }

    private func changed() {
        guard hasRead.count == 2 else { return }
        let isFirst = !isReady
        names = PathNames(categories + accounts)
        byPath = Dictionary(accounts.map { ($0.path, $0) }, uniquingKeysWith: { $1 })
        contexts = [:]
        isReady = true
        onChange?(isFirst)
    }

    var today: LedgerDay? { session.today }
    var sessionValues: Values { session.values }

    /// The account a row is on. Nil for one that was never listed.
    public func account(of row: RegisterTransaction) -> Components.Schemas.AccountOut? {
        row.accountPath.flatMap { byPath[$0] }
    }

    public func account(id: String) -> Components.Schemas.AccountOut? {
        accounts.first { $0.id == id || $0.path == id }
    }

    /// `Old Savings (closed)`
    public static func label(_ account: Components.Schemas.AccountOut) -> String {
        account.closedAt == nil ? account.name : "\(account.name) (closed)"
    }

    /// What the row is written with: it is seen from the account it is on.
    public func context(of row: RegisterTransaction) -> RegisterContext {
        context(path: row.accountPath ?? "")
    }

    public func context(path: String) -> RegisterContext {
        if let known = contexts[path] { return known }
        let account = byPath[path]
        let context = RegisterContext(
            accountPath: path, currency: account?.currency ?? "USD",
            // As the web: only an account that is known to have none speaks of no bank.
            hasFeed: account.map { $0.feedProvider != nil } ?? true, names: names,
            values: session.values, today: session.today)
        contexts[path] = context
        return context
    }
}
