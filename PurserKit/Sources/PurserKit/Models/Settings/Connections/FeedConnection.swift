import Foundation

/// A connection to a provider of bank data, with its banks.
public struct FeedConnection: Hashable, Sendable, Identifiable {
    public let id: String
    /// The provider's code, such as `simplefin`.
    public let provider: String
    /// It was removed. It stays in the server's list and nothing reaches it.
    public let isRemoved: Bool
    public let lastSynced: Date?
    public let fetchesToday: Int
    /// The provider can be asked for a stretch of days. Those requests share the day's 24.
    public let canFetchRange: Bool
    /// All the history the banks have was fetched.
    public let hasAllHistory: Bool
    public let fetchedBackTo: LedgerDay?
    /// The provider refused Purser itself since the last sync, in the server's words.
    public let refusal: String?
    /// Why its balances and mappings were never read, for an administrator.
    public let unread: String?
    public let staleDays: Int?
    public let banks: [BankLogin]
    /// What the last sync said that no bank and no account shows.
    public let messages: [String]

    init(
        _ connection: JSONValue, inventory: JSONValue?, discovered: [JSONValue] = [],
        unread: ErrorWords? = nil
    ) {
        id = connection.text("id") ?? ""
        provider = connection.text("provider") ?? ""
        isRemoved = connection.text("status") == "disabled"
        lastSynced = connection.moment("last_fetch_at")
        fetchesToday = connection.number("fetches_today") ?? 0
        canFetchRange = connection["supports_refetch"] != .bool(false)
        hasAllHistory = connection.flag("backfill_complete")
        fetchedBackTo = connection.day("backfill_cursor")
        refusal = isRemoved ? nil : inventory?.text("access_refused")
        self.unread = isRemoved ? nil : unread?.sentence
        staleDays = inventory?.number("stale_days")
        banks =
            isRemoved ? [] : BankLogin.list(inventory: inventory, discovered: discovered)
        messages = isRemoved ? [] : Self.messages(connection, banks)
    }

    public var providerName: String { FeedProvider.name(provider) }
    public var accounts: [FeedAccount] { banks.flatMap(\.accounts) }

    /// Pairs the connections with their inventories: by ID, or by place where the server gives a
    /// session no IDs. The inventory leaves removed connections out.
    static func list(
        _ connections: [JSONValue], inventory: [JSONValue], discovered: [String: [JSONValue]],
        unread: [String: ErrorWords] = [:]
    ) -> [FeedConnection] {
        let unnamed = inventory.filter { $0.text("connection_id") == nil }
        var place = 0
        return connections.map { connection in
            let id = connection.text("id") ?? ""
            var found = inventory.first { $0.text("connection_id") == id }
            if connection.text("status") != "disabled" {
                if found == nil, unnamed.indices.contains(place) { found = unnamed[place] }
                place += 1
            }
            return FeedConnection(
                connection, inventory: found, discovered: discovered[id] ?? [], unread: unread[id])
        }
    }

    static func messages(_ connection: JSONValue, _ banks: [BankLogin]) -> [String] {
        let issues = connection.list("last_issues")
        if issues.isEmpty { return connection.texts("last_errors").filter { !$0.isEmpty } }
        let shown = Set(
            banks.flatMap { [$0.issue] + $0.accounts.map(\.issue) }.compactMap { $0?.message })
        return issues.compactMap { issue in
            guard let message = issue.text("msg"), !shown.contains(message) else { return nil }
            guard let code = issue.text("code"), code != "gen." else { return message }
            return "\(code): \(message)"
        }
    }

    /// What is wrong, the worst first. Empty when all is well.
    public func problems(_ values: Values) -> [FeedState] {
        let unread = unread.map {
            FeedState("Could not load bank balances and mappings. \($0)", .bad)
        }
        return [unread].compactMap { $0 }
            + Self.problems(banks, refusal: refusal, staleDays: staleDays, values)
    }

    static func problems(
        _ banks: [BankLogin], refusal: String?, staleDays: Int?, _ values: Values
    ) -> [FeedState] {
        let accounts = banks.flatMap(\.accounts)
        let signIns = banks.count(where: \.needsLogin)
        let failing = banks.count { $0.issue != nil && !$0.needsLogin }
        let waiting = accounts.count(where: \.isWaiting)
        let stale = accounts.count(where: \.isStale)
        var problems: [FeedState] = []
        if let refusal, !refusal.isEmpty { problems.append(FeedState(refusal, .bad)) }
        if signIns > 0 {
            let count = values.count(signIns, "bank needs", "banks need")
            problems.append(FeedState("\(count) a new login", .bad))
        }
        if failing > 0 {
            let count = values.count(failing, "bank reports", "banks report")
            problems.append(FeedState("\(count) an error", .warning))
        }
        if waiting > 0 {
            let count = values.count(waiting, "account", "accounts")
            problems.append(FeedState("\(count) not in Purser yet", .warning))
        }
        if stale > 0 {
            let count = values.count(stale, "account", "accounts")
            let days = staleDays.map(String.init) ?? "a few"
            problems.append(
                FeedState("\(count) not updated in over \(days) days", .warning))
        }
        return problems
    }

    /// How the connection stands: its first problem, or that every bank is connected.
    public func state(_ values: Values) -> FeedState {
        if isRemoved { return FeedState("removed", .bad) }
        if let problem = problems(values).first { return problem }
        if banks.isEmpty { return FeedState("", .quiet) }
        return FeedState("All \(values.count(banks.count, "bank", "banks")) connected", .good)
    }

    // MARK: The pane's first line

    /// How many connections and accounts there are and when Purser asks them, and the problem to
    /// see to first, or how long ago the last sync was.
    public static func overview(
        _ connections: [FeedConnection], schedule: SyncTimes?, values: Values, now: Date
    ) -> (detail: String?, state: FeedState) {
        let live = connections.filter { !$0.isRemoved }
        guard !live.isEmpty else { return (nil, FeedState("No bank connected", .quiet)) }
        let accounts = live.flatMap(\.accounts).count { $0.isConnected && $0.path != nil }
        var detail = values.count(live.count, "bank connection", "bank connections")
        // Without an inventory there is nothing to count.
        if live.contains(where: { $0.staleDays != nil }) {
            detail += " with \(values.count(accounts, "account", "accounts"))"
        }
        detail += "."
        if let schedule {
            detail += " Purser checks \(live.count == 1 ? "it" : "them") \(schedule.words(values))."
        }
        let problem = problems(
            live.flatMap(\.banks), refusal: live.lazy.compactMap(\.refusal).first,
            staleDays: live.lazy.compactMap(\.staleDays).first, values
        ).first
        if let problem { return (detail, problem) }
        guard let last = live.compactMap(\.lastSynced).max() else {
            return (detail, FeedState("Not synced yet", .quiet))
        }
        return (detail, FeedState("Synced \(values.relative(last, now: now))", .good))
    }
}

/// A service that brings bank data in.
public struct FeedProvider: Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let about: String
    /// What it will be, where the server does not offer it yet.
    public let soon: String

    public static let simplefin = FeedProvider(
        id: "simplefin", name: "SimpleFIN",
        about: "Brings in your banks' and cards' transactions through SimpleFIN Bridge, a "
            + "subscription you pay SimpleFIN for, not Purser.",
        soon: "")
    public static let plaid = FeedProvider(
        id: "plaid", name: "Plaid",
        about: "Links a brokerage through your own Plaid account and keys, billed by Plaid, not "
            + "Purser.",
        soon: "Will link banks, cards and brokerages through your own Plaid account, billed by "
            + "Plaid.")

    static func name(_ id: String) -> String {
        [simplefin, plaid].first { $0.id == id }?.name ?? id
    }
}
