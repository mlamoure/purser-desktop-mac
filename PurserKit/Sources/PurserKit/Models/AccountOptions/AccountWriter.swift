import Foundation
import PurserAPI

/// Every change that the Account menu makes on the server, and nothing else does it. A change of
/// money (closing, a starting balance, a reconcile, a merge) is previewed by the same call with
/// `dry_run`, so what a person reads is what the server then does.
@MainActor public struct AccountWriter {
    public let account: String
    let client: PurserClient
    let reads: Reads

    /// Nil without a server.
    public init?(account: String, session: AppSession) {
        guard let client = session.client, let reads = session.reads else { return nil }
        self.init(account: account, client: client, reads: reads)
    }

    init(account: String, client: PurserClient, reads: Reads) {
        self.account = account
        self.client = client
        self.reads = reads
    }

    private var path: String { "/accounts/\(account)" }

    /// The account as it is now: what a sheet starts with.
    public func settings() async throws -> AccountSettings {
        try await client.get(.get(path), as: AccountSettings.self)
    }

    // MARK: Settings

    /// Sends what a sheet changed. Nothing is sent when nothing did.
    public func save(_ draft: AccountDraft) async throws {
        let changes = draft.changes
        guard !changes.isEmpty else { return }
        try await write(.json("PATCH", path, .object(changes)))
    }

    /// Hiding and unhiding are each other's exact reverse.
    public func setHidden(_ isHidden: Bool) async throws {
        try await write(.json("PATCH", path, ["hidden": .bool(isHidden)]))
    }

    /// The lists put a group's favorites first, for everyone who signs in.
    public func setFavorite(_ isFavorite: Bool) async throws {
        try await write(.json("PATCH", path, ["favorite": .bool(isFavorite)]))
    }

    // MARK: Closing

    /// `category` takes the final balancing transaction, for a balance that is not zero.
    public func close(category: String?) async throws {
        try await write(
            .json(
                "POST", "\(path)/close",
                category.map { ["adjustment_category": .string($0)] } ?? [:]))
    }

    public func reopen() async throws {
        try await write(APIRequest(method: "POST", path: "\(path)/reopen"))
    }

    // MARK: Balances

    /// `again` counts a starting balance anew that is there already.
    public func startingBalance(again: Bool, dryRun: Bool) async throws -> StartingBalance.Answer {
        try await send(
            "\(path)/starting-balance", ["reset": .bool(again), "dry_run": .bool(dryRun)],
            dryRun: dryRun)
    }

    func reconcile(_ question: Reconcile.Question, dryRun: Bool) async throws -> Reconcile.Figures {
        try await send("\(path)/reconcile", question.body(dryRun: dryRun), dryRun: dryRun)
    }

    func reconcile(_ cash: CashReconcile, dryRun: Bool) async throws -> CashReconcile.Answer {
        try await send("\(path)/reconcile", cash.body(dryRun: dryRun), dryRun: dryRun)
    }

    // MARK: Split entries

    func merge(_ selection: MergeModel.Selection, options: LinkOptions?, dryRun: Bool) async throws
        -> MergeModel.Answer
    {
        try await send(
            "/merges", selection.body(account: account, options: options, dryRun: dryRun),
            dryRun: dryRun)
    }

    /// Leaves an entry as recorded: it no longer waits for a bank row.
    func keep(_ entry: MergeModel.Entry) async throws {
        try await write(
            .json(
                "POST", "/merges/keep",
                [
                    "account": .string(account), "dry_run": false,
                    "entries": [
                        [
                            "transaction_id": .string(entry.transaction),
                            "line": .number(Decimal(entry.line)),
                        ]
                    ],
                ]))
    }

    // MARK: Reading for the sheets

    /// What closing an account can book its balance to.
    public func categories() async throws -> [Components.Schemas.AccountOut] {
        try await client.get(.get("/categories"), as: [Components.Schemas.AccountOut].self)
    }

    /// The open assets, one of which may secure a loan, and the one that does whatever became of it.
    public func assets(for loan: AccountSettings) async throws -> [AccountSettings] {
        try await client.get(
            .get("/accounts", query: [("include_hidden", "true"), ("include_closed", "true")]),
            as: [AccountSettings].self
        ).filter { $0.type == "property" && (!$0.isClosed || $0.id == loan.securedBy) }
    }

    /// The closing day that a card's history suggests, and why.
    public func closingDay() async throws -> (day: Int?, reason: String) {
        let cycle = try await client.get(
            .get("\(path)/statement-cycle"), as: Components.Schemas.StatementCycleOut.self)
        return (cycle.suggestedCloseDay, cycle.suggestionDetail)
    }

    // MARK: Sending

    private func send<T: Decodable>(_ path: String, _ body: JSONValue, dryRun: Bool) async throws
        -> T
    {
        let request = APIRequest.json("POST", path, body)
        // A preview changes nothing, so nothing is read again for it.
        if dryRun { return try await client.write(request).decode(T.self) }
        return try await write(request).decode(T.self)
    }

    /// Whatever became of the change, the pages read again: an answer that was lost on the way
    /// may have been a yes.
    @discardableResult private func write(_ request: APIRequest) async throws -> APIAnswer {
        defer {
            reads.refresh(
                "/accounts", path, "\(path)/charts/balance", "/charts/net-worth", "/transactions",
                "/merges", "/categories", "/attention/summary")
        }
        return try await client.write(request)
    }
}
