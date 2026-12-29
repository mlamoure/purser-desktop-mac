import Foundation
import Observation
import PurserAPI

/// The Overview's reads, each on its own: one that fails says so in its group, and the others show.
/// The net worth and spending charts are read where they are drawn.
@MainActor @Observable public final class OverviewModel {
    /// What a group shows, and why its last read failed. What was read before still stands.
    public struct Part<Value: Sendable & Equatable>: Sendable, Equatable {
        public fileprivate(set) var value: Value?
        public fileprivate(set) var problem: String?

        public var isLoading: Bool { value == nil && problem == nil }

        /// `what` as in "Could not load recent transactions: …".
        fileprivate mutating func take(_ result: Result<Value, PurserError>, _ failure: String) {
            switch result {
            case .success(let new):
                if value != new { value = new }
                problem = nil
            case .failure(let error): problem = "\(failure): \(ErrorWords(error).sentence)"
            }
        }
    }

    public private(set) var attention = Part<AttentionPreview>()
    public private(set) var coming = Part<[OverviewRow]>()
    /// Without the schedules no amount is marked as an estimate.
    public private(set) var schedulesProblem: String?
    public private(set) var forecasts: [ForecastLine] = []
    public private(set) var recent = Part<[OverviewRow]>()
    public private(set) var unvested = Part<UnvestedStock?>()
    /// Only with exactly one active budget.
    public private(set) var budget = Part<BudgetLine?>()
    public private(set) var setup = SetupSteps.empty

    /// How many days Coming up looks ahead, and how many rows a list has.
    public static let days = 30
    static let rows = 8
    /// How many checking accounts have a forecast line.
    static let forecastAccounts = 2

    private typealias Account = Components.Schemas.AccountOut
    private typealias Page = Components.Schemas.SearchPage

    @ObservationIgnored private let reads: Reads
    @ObservationIgnored private var values: Values
    @ObservationIgnored private var today: LedgerDay?
    @ObservationIgnored private var watches: [String: Watch] = [:]

    // The answers the rows are made of.
    @ObservationIgnored private var accounts: [Account] = []
    @ObservationIgnored private var categories: [Account] = []
    @ObservationIgnored private var estimated: Set<String> = []
    @ObservationIgnored private var comingPage: Result<Page, PurserError>?
    @ObservationIgnored private var recentPage: Result<Page, PurserError>?
    @ObservationIgnored private var checking: [AccountSummary] = []
    @ObservationIgnored private var balances: [String: Result<BalanceRead, PurserError>] = [:]
    @ObservationIgnored private var potential: Components.Schemas.PotentialNetWorthOut?
    @ObservationIgnored private var expense: Components.Schemas.BudgetExpenseTotalsOut?
    @ObservationIgnored private var administrator: SetupReads?

    public init(reads: Reads, values: Values) {
        self.reads = reads
        self.values = values
        readNames()
        watch(
            "attention", .get("/attention/summary"), as: Components.Schemas.AttentionSummaryOut.self
        ) {
            $0.attention.take(
                $1.map(AttentionPreview.init), "Needs attention could not be checked")
        }
        let posted = [("status", "pending"), ("status", "posted"), ("limit", String(Self.rows))]
        watch("recent", .get("/transactions", query: posted), as: Page.self) {
            $0.recentPage = $1
            $0.showRecent()
        }
        watch(
            "potential", .get("/networth/potential"),
            as: Components.Schemas.PotentialNetWorthOut.self
        ) {
            if case .success(let read) = $1 { $0.potential = read }
            let values = $0.values
            $0.unvested.take(
                $1.map { UnvestedStock($0, values: values) }, "Unvested values unavailable")
        }
        watch("budgets", .get("/budgets"), as: [Components.Schemas.BudgetOut].self) {
            $0.take(budgets: $1)
        }
    }

    /// What the session knows of the day, the Mac's formats and the person. Called whenever one of
    /// them changes.
    public func update(today: LedgerDay?, values: Values, isAdministrator: Bool) {
        let isOtherDay = today != self.today
        let isOtherForm =
            values.locale != self.values.locale || values.timeZone != self.values.timeZone
        self.today = today
        self.values = values
        if isOtherDay, let today { readComing(from: today) }
        if isOtherForm { showAgain() }
        if isAdministrator != (administrator != nil) {
            administrator =
                isAdministrator
                ? SetupReads(reads: reads) { [weak self] in self?.setup = $0 } : nil
            if isPaused { administrator?.pause(true) }
            if !isAdministrator { setup = .empty }
        }
    }

    /// Reads nothing while nobody can see the page.
    public var isPaused = false {
        didSet {
            guard isPaused != oldValue else { return }
            for watch in watches.values { isPaused ? watch.pause() : watch.resume() }
            administrator?.pause(isPaused)
        }
    }

    /// Asks again now for what a group shows, after a failure.
    public enum Group: Sendable { case attention, coming, recent, unvested, budget }

    public func tryAgain(_ group: Group) {
        switch group {
        case .attention: reads.refresh("/attention/summary")
        case .coming:
            reads.refresh("/transactions", "/schedules")
            for account in checking { reads.refresh("/accounts/\(account.id)/charts/balance") }
        case .recent: reads.refresh("/transactions", "/accounts", "/categories")
        case .unvested: reads.refresh("/networth/potential")
        case .budget:
            reads.refresh("/budgets")
            if let budgetPath { reads.refresh(budgetPath) }
        }
    }

    // MARK: Reading

    private func watch<T: Decodable & Sendable>(
        _ name: String, _ request: APIRequest, as type: T.Type,
        _ take: @escaping @MainActor (OverviewModel, Result<T, PurserError>) -> Void
    ) {
        let watch = reads.watch(request, as: type) { [weak self] result in
            if let self { take(self, result) }
        }
        if isPaused { watch.pause() }
        watches[name] = watch
    }

    private func readNames() {
        // The session's own read, which this shares.
        watch(
            "accounts", .get("/accounts", query: [("include_balances", "true")]),
            as: [Account].self
        ) { model, result in
            guard let accounts = try? result.get() else { return }
            model.accounts = accounts
            model.readForecasts(accounts.compactMap(AccountSummary.init))
            model.showRows()
        }
        watch("categories", .get("/categories"), as: [Account].self) { model, result in
            guard let categories = try? result.get() else { return }
            model.categories = categories
            model.showRows()
        }
    }

    private func readComing(from today: LedgerDay) {
        let query = [
            ("status", "expected"), ("start", today.iso),
            ("end", today.adding(days: Self.days).iso), ("sort", "date"), ("direction", "asc"),
            ("limit", String(Self.rows)),
        ]
        watch("coming", .get("/transactions", query: query), as: Page.self) { model, result in
            model.comingPage = result
            // Which of the amounts are estimates is the schedules' to say.
            let isScheduled = (try? result.get().items.contains { $0.scheduleId != nil }) ?? false
            if isScheduled, model.watches["schedules"] == nil { model.readSchedules() }
            model.showComing()
        }
    }

    private func readSchedules() {
        watch("schedules", .get("/schedules"), as: [Schedule].self) { model, result in
            switch result {
            case .success(let schedules):
                model.schedulesProblem = nil
                model.estimated = Set(schedules.filter(\.isEstimated).map(\.id))
                model.showComing()
            case .failure(let error):
                model.schedulesProblem =
                    "Could not load schedules: \(ErrorWords(error).sentence)"
            }
        }
    }

    /// Only what Coming up asks of a schedule.
    private struct Schedule: Decodable, Sendable {
        let id: String
        let amountType: String

        var isEstimated: Bool { amountType == "estimated" }

        enum CodingKeys: String, CodingKey {
            case id
            case amountType = "amount_type"
        }
    }

    private func readForecasts(_ accounts: [AccountSummary]) {
        checking = Array(accounts.filter { $0.type == "checking" }.prefix(Self.forecastAccounts))
        let names = Set(checking.map { "forecast \($0.id)" })
        for name in watches.keys where name.hasPrefix("forecast ") && !names.contains(name) {
            watches[name] = nil
        }
        for account in checking where watches["forecast \(account.id)"] == nil {
            let chart = ChartRequest.balance(
                account: account.id, history: nil, forecast: Self.days)
            watch("forecast \(account.id)", chart.request, as: BalanceRead.self) {
                $0.balances[account.id] = $1
                $0.showForecasts()
            }
        }
        showForecasts()
    }

    private func take(budgets result: Result<[Components.Schemas.BudgetOut], PurserError>) {
        switch result {
        case .failure: budget.take(result.map { _ in nil }, "Could not load budgets")
        case .success(let budgets):
            let active = budgets.filter(\.isActive)
            // With several, none of them is "the" budget.
            let path = active.count == 1 ? "/budgets/\(active[0].id)/status" : nil
            guard path != budgetPath || path == nil else { return }
            budgetPath = path
            watches["budget"] = nil
            expense = nil
            budget = Part(value: .some(nil))
            guard let path else { return }
            watch("budget", .get(path), as: Components.Schemas.BudgetStatusOut.self) {
                if case .success(let status) = $1 { $0.expense = status.totals.expense }
                let values = $0.values
                $0.budget.take(
                    $1.map { BudgetLine($0.totals.expense, values: values) },
                    "Could not load the budget")
            }
        }
    }

    @ObservationIgnored private var budgetPath: String?

    // MARK: Showing

    private var names: PathNames { PathNames(categories + accounts) }

    private func rows(
        _ page: Page, estimated: Set<String> = []
    ) -> [OverviewRow] {
        let names = names
        let byPath = Dictionary(accounts.map { ($0.path, $0) }) { _, last in last }
        return page.items.map {
            OverviewRow($0, names: names, accounts: byPath, estimated: estimated)
        }
    }

    private func showRows() {
        showRecent()
        showComing()
    }

    // Rows wait for the names, so that none shows a path's words first and its name after.
    private var hasNames: Bool { !accounts.isEmpty && !categories.isEmpty }

    private func showRecent() {
        guard let recentPage else { return }
        if case .success(let page) = recentPage, !page.items.isEmpty, !hasNames { return }
        recent.take(recentPage.map { rows($0) }, "Could not load recent transactions")
    }

    private func showComing() {
        guard let comingPage else { return }
        if case .success(let page) = comingPage, !page.items.isEmpty, !hasNames { return }
        coming.take(
            comingPage.map { rows($0, estimated: estimated) },
            "Could not load expected transactions")
    }

    private func showForecasts() {
        let lines = checking.compactMap { account -> ForecastLine? in
            switch balances[account.id] {
            case .success(let read):
                ForecastLine(account, read, days: Self.days, values: values)
            case .failure(let error): ForecastLine(failed: account, error)
            case nil: nil
            }
        }
        if lines != forecasts { forecasts = lines }
    }

    /// Every text again, for another region's formats.
    private func showAgain() {
        showForecasts()
        if let potential { unvested.value = UnvestedStock(potential, values: values) }
        if let expense { budget.value = BudgetLine(expense, values: values) }
    }
}

/// The reads behind the setup steps, which only an administrator may make.
@MainActor private final class SetupReads {
    private struct Connection: Decodable, Sendable {
        let id: String
        let lastFetchAt: String?

        enum CodingKeys: String, CodingKey {
            case id
            case lastFetchAt = "last_fetch_at"
        }
    }

    private let reads: Reads
    private let onChange: (SetupSteps) -> Void
    private var watches: [Watch] = []
    private var banks: [String: Watch] = [:]
    private var isPaused = false

    private var config: Result<SetupSteps.Config, PurserError>?
    private var tokens: Result<[SetupSteps.Token], PurserError>?
    private var connections: Result<[Connection], PurserError>?
    private var accounts: [String: Result<[SetupSteps.BankAccount], PurserError>] = [:]

    init(reads: Reads, onChange: @escaping (SetupSteps) -> Void) {
        self.reads = reads
        self.onChange = onChange
        watches = [
            reads.watch(.get("/config"), as: SetupSteps.Config.self) { [weak self] in
                self?.config = $0
                self?.show()
            },
            reads.watch(.get("/tokens"), as: [SetupSteps.Token].self) { [weak self] in
                self?.tokens = $0
                self?.show()
            },
            reads.watch(.get("/connections"), as: [Connection].self) { [weak self] in
                self?.connections = $0
                self?.readBanks()
                self?.show()
            },
        ]
    }

    func pause(_ on: Bool) {
        isPaused = on
        for watch in watches + banks.values { on ? watch.pause() : watch.resume() }
    }

    /// The connections that have brought anything: the server refuses this read before that.
    private var fetched: [String] {
        ((try? connections?.get()) ?? []).filter { $0.lastFetchAt != nil }.map(\.id)
    }

    private func readBanks() {
        let fetched = fetched
        for id in banks.keys where !fetched.contains(id) {
            banks[id] = nil
            accounts[id] = nil
        }
        for id in fetched where banks[id] == nil {
            let watch = reads.watch(
                .get("/connections/\(id)/discovered"), as: [SetupSteps.BankAccount].self
            ) { [weak self] in
                self?.accounts[id] = $0
                self?.show()
            }
            if isPaused { watch.pause() }
            banks[id] = watch
        }
    }

    /// Once every read has answered, so that no step comes and goes while the page opens.
    private func show() {
        guard let config, let tokens, let connections else { return }
        let fetched = fetched
        guard fetched.allSatisfy({ accounts[$0] != nil }) else { return }
        var answers = SetupSteps.Answers()
        answers.config = try? config.get()
        answers.tokens = try? tokens.get()
        if let all = try? connections.get() {
            answers.connections = all.map { connection in
                // One that brought nothing yet has no accounts, which is no failure.
                accounts[connection.id].map { answer in
                    (try? answer.get())?.map { account in
                        var account = account
                        account.connection = connection.id
                        return account
                    }
                } ?? []
            }
        }
        onChange(SetupSteps(answers))
    }
}
