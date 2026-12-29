import Foundation
import PurserAPI

/// What one connection's sync brought.
public struct SyncEntry: Hashable, Sendable {
    public struct Account: Hashable, Sendable {
        public let id: String
        public let imported: Int
        /// The day the bank says its balance is of.
        public let bankDay: LedgerDay?

        public init(id: String, imported: Int, bankDay: LedgerDay? = nil) {
            self.id = id
            self.imported = imported
            self.bankDay = bankDay
        }
    }

    public let connection: String
    /// The service's code, such as `simplefin`.
    public let provider: String
    /// Why it did not sync, in the service's own words. Nil when it did.
    public let failure: String?
    public let accounts: [Account]
    /// The rows that came, and the pending ones that a posted row replaced.
    public let imported: Int
    public let replaced: Int
    /// The service reported something a person may have to look at.
    public let hasIssues: Bool
    /// What it did about an outage.
    public let repair: GapRepair?

    public init(
        connection: String, provider: String, failure: String? = nil, accounts: [Account] = [],
        imported: Int = 0, replaced: Int = 0, hasIssues: Bool = false, repair: GapRepair? = nil
    ) {
        self.connection = connection
        self.provider = provider
        self.failure = failure
        self.accounts = accounts
        self.imported = imported
        self.replaced = replaced
        self.hasIssues = hasIssues
        self.repair = repair
    }

    /// One entry of a sync of every connection.
    init(_ entry: Components.Schemas.ConnectionSyncOut) {
        self.init(
            connection: entry.connectionId, provider: entry.provider,
            failure: entry.ok ? nil : entry.error ?? "the sync failed",
            accounts: (entry.accounts ?? []).map(Account.init), imported: entry.imported ?? 0,
            replaced: entry.voidedPendings ?? 0,
            hasIssues: entry.ok && !((entry.issues ?? []).isEmpty && (entry.errors ?? []).isEmpty),
            repair: entry.gapRepair.flatMap(GapRepair.init))
    }

    /// The answer to a sync of one connection.
    init(_ answer: Components.Schemas.SyncOut, of connection: BankConnection) {
        self.init(
            connection: connection.id, provider: connection.provider,
            accounts: (answer.accounts ?? []).map(Account.init), imported: answer.imported,
            replaced: answer.voidedPendings,
            hasIssues: !((answer.issues ?? []).isEmpty && answer.errors.isEmpty),
            repair: answer.gapRepair.flatMap(GapRepair.init))
    }

    /// Whether anything came, so that the server goes on working on it after its answer.
    var broughtRows: Bool {
        failure == nil && (imported > 0 || replaced > 0 || accounts.contains { $0.imported > 0 })
    }
}

extension SyncEntry.Account {
    init(_ account: Components.Schemas.SyncAccountOut) {
        self.init(
            id: account.accountId, imported: account.imported,
            bankDay: account.balanceDate.flatMap(LedgerDay.init))
    }
}

/// How a sync ended, for the window that asked for it.
public enum SyncResult: Hashable, Sendable {
    /// `account` when only that account's connection was asked for.
    case entries([SyncEntry], account: String?)
    case failed(ErrorWords)

    /// Whether Settings › Connections has more to say.
    public var concernsConnections: Bool {
        switch self {
        case .entries(let entries, _): entries.contains { $0.failure != nil || $0.hasIssues }
        case .failed: false
        }
    }

    /// The line it leaves, in the web's words.
    public func words(_ values: Values) -> String {
        switch self {
        case .failed(let why): "Sync failed: \(why.sentence)"
        case .entries(let entries, let account?): words(entries, of: account, values)
        case .entries(let entries, nil): words(entries, values)
        }
    }

    private func words(_ entries: [SyncEntry], of id: String, _ values: Values) -> String {
        let account = entries.flatMap(\.accounts).first { $0.id == id }
        let imported = account?.imported ?? 0
        var parts = [Self.rows(imported, values)]
        if imported == 0, let day = account?.bankDay {
            parts.append("Bank last reported \(values.day(day))")
        }
        if entries.contains(where: \.hasIssues) {
            parts.append(
                "\(Self.names(entries.filter(\.hasIssues), values)) reported with the latest sync")
        }
        return parts.joined(separator: " · ")
    }

    private func words(_ entries: [SyncEntry], _ values: Values) -> String {
        let synced = entries.filter { $0.failure == nil }
        let failed = entries.filter { $0.failure != nil }
        let imported = synced.flatMap(\.accounts).reduce(0) { $0 + $1.imported }
        var parts = [Self.rows(imported, values)]
        parts.append(
            failed.isEmpty
                ? "\(values.count(synced.count, "connection", "connections")) synced"
                : "\(synced.count) of \(values.count(entries.count, "connection", "connections")) "
                    + "synced")
        for entry in failed {
            let provider = values.choice(.bankProvider, entry.provider)
            parts.append("\(provider) did not sync: \(entry.failure ?? "")")
        }
        let reported = synced.filter(\.hasIssues)
        if !reported.isEmpty {
            parts.append("\(Self.names(reported, values)) reported with the latest sync")
        }
        return parts.joined(separator: " · ")
    }

    private static func rows(_ count: Int, _ values: Values) -> String {
        count > 0
            ? values.count(count, "new transaction", "new transactions") : "No new transactions"
    }

    /// Each service once: "SimpleFIN and Plaid".
    private static func names(_ entries: [SyncEntry], _ values: Values) -> String {
        var names: [String] = []
        for entry in entries {
            let name = values.choice(.bankProvider, entry.provider)
            if !names.contains(name) { names.append(name) }
        }
        return names.joined(separator: " and ")
    }
}
