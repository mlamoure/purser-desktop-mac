import Foundation

/// Giving several transactions one category: what the server says each of them would do, and what
/// it did (`POST /transactions/categorize`).
public struct CategoryChanges: Decodable, Hashable, Sendable {
    public struct Row: Decodable, Hashable, Sendable {
        public let id: String
        /// `changed`, `unchanged` or `refused`.
        let result: String
        /// Of the row that has the category now: a posted transaction's replacement.
        let current: String?
        /// Why it was refused.
        let reason: String?

        enum CodingKeys: String, CodingKey {
            case result, reason
            case id = "transaction_id"
            case current = "id"
        }

        public var changes: Bool { result == "changed" }
        public var isRefused: Bool { result == "refused" }

        /// `Dining → Groceries`, `Already Groceries`, or the server's reason.
        public func words(from old: String, to new: String) -> String {
            switch result {
            case "changed": return "\(old) → \(new)"
            case "unchanged": return "Already \(new)"
            default:
                guard let reason = reason?.nonblank else { return "Refused" }
                return reason.prefix(1).uppercased() + reason.dropFirst()
            }
        }
    }

    let isPreview: Bool
    public let rows: [Row]

    enum CodingKeys: String, CodingKey {
        case isPreview = "dry_run"
        case rows = "results"
    }

    /// The most transactions of one request.
    public static let most = 500

    public var changed: Int { rows.count(where: \.changes) }

    /// `Change 3 Categories`
    public var action: String {
        changed == 1 ? "Change 1 Category" : "Change \(changed.formatted()) Categories"
    }

    /// The preview and the change are the same request but for `isPreview`.
    static func request(_ ids: [String], to category: String, isPreview: Bool) -> APIRequest {
        .json(
            "POST", "/transactions/categorize",
            [
                "transaction_ids": .array(ids.map { .string($0) }),
                "category": .string(category), "dry_run": .bool(isPreview),
            ])
    }

    /// A preview is agreed to for these rows in this order, never for another selection's.
    func isAbout(_ ids: [String], isPreview: Bool) -> Bool {
        self.isPreview == isPreview && rows.map(\.id) == ids
            && rows.allSatisfy { ["changed", "unchanged", "refused"].contains($0.result) }
    }

    /// The rows that carry a changed category now, by the ones that were named.
    var replaced: [String: String] {
        Dictionary(
            rows.compactMap { row in row.current.map { (row.id, $0) } }, uniquingKeysWith: { $1 }
        ).filter { $0.key != $0.value }
    }
}

extension RegisterTransaction {
    /// Whether it has one category, which a person may change and the AI may be asked for: a row the
    /// bank has, no split, no transfer, no row that Purser made. The server knows the rest, a
    /// closed account for example, and says so.
    var takesCategory: Bool {
        splitLines == 0 && merge == nil && !isTransfer && !securitiesTrade && !valueChange
            && !startingBalance && !openingBalance && !balanceAdjustment && void == nil
            && !waitingForBank && (status == "pending" || status == "posted")
    }
}

/// Changes to rows of any account.
@MainActor public final class RowChanges {
    private let session: AppSession
    private let client: PurserClient
    private let reads: Reads
    private let accounts: RowAccounts
    /// Rows changed here a moment ago: a person knows what they clicked, so these do not glow.
    private var own: [String: ContinuousClock.Instant] = [:]

    init(session: AppSession, client: PurserClient, reads: Reads, accounts: RowAccounts) {
        self.session = session
        self.client = client
        self.reads = reads
        self.accounts = accounts
    }

    func isOwn(_ id: String) -> Bool {
        own[id].map { ContinuousClock.now - $0 < .seconds(5) } ?? false
    }

    func touched(_ id: String) { own[id] = .now }

    var canWrite: Bool { session.person?.canWrite != false }

    // MARK: The cleared mark

    /// Whether every one of these rows takes the mark, and which: true marks them cleared.
    public func marking(_ rows: [RegisterTransaction]) -> Bool? {
        guard canWrite, !rows.isEmpty else { return nil }
        let toggles = rows.map { row in
            accounts.account(of: row) == nil
                ? nil : ClearedMark(row, in: accounts.context(of: row))?.toggled
        }
        if toggles.contains(where: { $0 == nil }) { return nil }
        return toggles.contains(true)
    }

    /// Marks each row on the account it is listed under, or takes its mark away.
    public func mark(_ rows: [RegisterTransaction], cleared: Bool) async throws {
        defer { refresh() }
        for row in rows {
            guard let account = accounts.account(of: row) else { continue }
            own[row.id] = .now
            _ = try await client.write(
                ClearedMark.request(row.id, account: account.id, cleared: cleared))
        }
    }

    // MARK: Categories

    public func takeCategory(_ rows: [RegisterTransaction]) -> Bool {
        canWrite && !rows.isEmpty && rows.count <= CategoryChanges.most
            && rows.allSatisfy(\.takesCategory)
    }

    /// What giving these rows the category would do. Nothing is written.
    public func preview(_ ids: [String], category: String) async throws -> CategoryChanges {
        try await categorize(ids, category, isPreview: true)
    }

    /// Gives them the category. Answers which rows were replaced by new ones.
    @discardableResult
    public func change(_ ids: [String], category: String) async throws -> [String: String] {
        defer { refresh() }
        let done = try await categorize(ids, category, isPreview: false)
        for row in done.rows where row.changes { own[row.current ?? row.id] = .now }
        return done.replaced
    }

    private func categorize(
        _ ids: [String], _ category: String, isPreview: Bool
    ) async throws -> CategoryChanges {
        let request = CategoryChanges.request(ids, to: category, isPreview: isPreview)
        let answer = try await client.write(request).decode(CategoryChanges.self)
        guard answer.isAbout(ids, isPreview: isPreview) else {
            throw PurserError.unreadable("an answer about other transactions")
        }
        return answer
    }

    private func refresh() {
        reads.refresh(
            "/transactions", "/transactions/selection", "/accounts", "/attention/summary")
    }
}
