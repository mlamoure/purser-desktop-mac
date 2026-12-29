import Foundation
import Observation
import PurserAPI

/// Everything the Budgets page reads and changes.
@MainActor @Observable public final class BudgetsModel {
    public typealias Account = Components.Schemas.AccountOut

    /// Called when anything the page shows is another one.
    @ObservationIgnored public var onChange: () -> Void = {}
    /// Called with the rows that began to glow, or that stopped.
    @ObservationIgnored public var onGlow: (_ rows: Set<BudgetRow.ID>, _ isLit: Bool) -> Void = {
        _, _ in
    }

    /// Every budget, archived ones too. Nil until they are read.
    public private(set) var budgets: [Budget]?
    public private(set) var categories: [Account] = []
    public private(set) var detail: BudgetDetail?
    public private(set) var status: BudgetStatus?
    /// The period `status` is about.
    private var statusPeriod: String?
    public private(set) var rows: [BudgetRow] = []
    public private(set) var problem: PurserError?
    public private(set) var showsArchived = false
    public private(set) var mode = BudgetView.Mode.month
    public private(set) var applyFrom = BudgetView.ApplyFrom.period
    /// The month on screen, once the person or a link chose one; else the current one.
    private var month: LedgerDay?
    public private(set) var today: LedgerDay?
    private var chosen: Budget.ID?

    public let values: Values
    @ObservationIgnored private let client: PurserClient
    @ObservationIgnored private let reads: Reads
    @ObservationIgnored private var watches: [Watch] = []
    @ObservationIgnored private var detailWatch: (id: String, watch: Watch)?
    @ObservationIgnored private var statusWatch: (request: APIRequest, watch: Watch)?
    @ObservationIgnored private let glows = RowGlow<BudgetRow>()

    public init(
        client: PurserClient, reads: Reads, values: Values, today: LedgerDay?,
        link: BudgetLink = BudgetLink()
    ) {
        self.client = client
        self.reads = reads
        self.values = values
        self.today = today
        chosen = link.budget
        if let period = link.period {
            mode = period.mode
            month = period.month
        }
        let every = APIRequest.get("/budgets", query: [("include_archived", "true")])
        watches = [
            reads.watch(every, as: [Budget].self) { [weak self] in
                self?.take($0) { model, budgets in
                    // A link may lead to an archived one.
                    if model.budgets == nil, let id = model.chosen {
                        model.showsArchived =
                            budgets.first { $0.id == id }.map(\.isArchived) ?? model.showsArchived
                    }
                    model.budgets = budgets
                    model.watchBudget()
                }
            },
            reads.watch(.get("/categories"), as: [Account].self) { [weak self] in
                self?.take($0) { $0.categories = $1 }
            },
            reads.onChange { [weak self] notice in
                guard let self else { return }
                // A notice names the budget, not the line: the answer shows which it was.
                glows.expect(notice, in: lines)
            },
        ]
        glows.onChange = { [weak self] ids in
            guard let self else { return }
            let lit = ids.filter { self.glows.state(of: $0) != nil }
            if !lit.isEmpty { onGlow(Set(lit), true) }
            let faded = Set(ids).subtracting(lit)
            if !faded.isEmpty { onGlow(faded, false) }
        }
    }

    // MARK: What is on screen

    /// The budgets the person can choose from.
    public var listed: [Budget] { (budgets ?? []).filter { showsArchived || !$0.isArchived } }

    /// The chosen budget, else the active one, else the first that is not archived.
    public var budget: Budget? {
        let listed = listed
        return listed.first { $0.id == chosen } ?? listed.first(where: \.isActive)
            ?? listed.first { !$0.isArchived } ?? listed.first
    }

    public var hasArchived: Bool { budgets?.contains(where: \.isArchived) == true }

    /// The period on screen. Nil until the server has said which day it is.
    public var view: BudgetView? {
        guard let today, let budget else { return nil }
        return BudgetView(
            mode: mode, month: month ?? today, today: today, startsOn: budget.startsOn,
            applyFrom: applyFrom)
    }

    /// Whether what is shown is of the budget and the period on screen, and not of the one before.
    public var isCurrent: Bool {
        guard let budget, let view else { return false }
        return detail?.budget.id == budget.id && status?.budget.id == budget.id
            && statusPeriod == view.period
    }

    public var names: PathNames { PathNames(categories) }

    /// The categories a line can be about. Corrections of a balance are never spending.
    public var categoryList: CategoryList {
        CategoryList(
            categories: categories, accounts: [], account: nil,
            offer: CategoryList.Offer(transfers: false))
    }

    public func target(_ row: BudgetRow) -> BudgetTarget? {
        row.line.flatMap { detail?.targets[$0.category] }
    }

    /// The amount a person can change in this row.
    public func editable(_ row: BudgetRow) -> BudgetVersion? {
        guard isCurrent, let view, budget?.isArchived == false, let target = target(row),
            view.canEdit(target)
        else { return nil }
        return view.shown(target)
    }

    // MARK: Choosing

    public func update(today: LedgerDay?) {
        guard today != self.today else { return }
        self.today = today
        watchBudget()
        onChange()
    }

    public func choose(_ id: Budget.ID) {
        guard id != budget?.id else { return }
        chosen = id
        applyFrom = .period
        watchBudget()
        onChange()
    }

    public func showArchived(_ shows: Bool) {
        showsArchived = shows
        watchBudget()
        onChange()
    }

    public func show(_ mode: BudgetView.Mode) {
        self.mode = mode
        watchBudget()
        onChange()
    }

    /// Nil goes back to the current period.
    public func show(month: LedgerDay?) {
        self.month = month
        watchBudget()
        onChange()
    }

    public func apply(from: BudgetView.ApplyFrom) {
        applyFrom = from
        onChange()
    }

    // MARK: Reading

    private func watchBudget() {
        guard let budget, let view else {
            detailWatch = nil
            statusWatch = nil
            detail = nil
            status = nil
            rows = []
            return
        }
        let id = budget.id
        if detailWatch?.id != id {
            detailWatch = nil
            detailWatch = (
                id,
                reads.watch(Self.detail(of: id), as: BudgetDetail.self) { [weak self] answer in
                    self?.take(answer) { $0.detail = $1 }
                }
            )
        }
        let period = view.period
        let request = Self.status(of: id, in: period)
        if statusWatch?.request != request {
            statusWatch = nil
            statusWatch = (
                request,
                reads.watch(request, as: BudgetStatus.self) { [weak self] answer in
                    self?.take(answer) {
                        $0.status = $1
                        $0.statusPeriod = period
                    }
                }
            )
        }
    }

    private func take<T>(_ answer: Result<T, PurserError>, _ apply: (BudgetsModel, T) -> Void) {
        let before = (period: statusPeriod, budget: status?.budget.id)
        let old = lines
        switch answer {
        case .success(let value):
            problem = nil
            apply(self, value)
        case .failure(let error): problem = error
        }
        makeRows()
        // Another period or budget is no change of a line.
        if before.period == statusPeriod, before.budget == status?.budget.id, !old.isEmpty {
            glows.apply(old: old, new: lines, notice: nil) {
                $0.budget != $1.budget || $0.actual != $1.actual || $0.left != $1.left
                    || $0.period != $1.period
            }
        } else {
            glows.clear()
        }
        onChange()
    }

    private func makeRows() {
        guard let status, let mode = statusPeriod.map({ $0.count == 4 }) else {
            rows = []
            return
        }
        rows = BudgetRows(names: names, values: values, targets: detail?.targets ?? [:])
            .sections(status, mode ? .year : .month)
    }

    /// The rows of lines, wherever they are in the outline.
    public var lines: [BudgetRow] {
        func found(in rows: [BudgetRow]) -> [BudgetRow] {
            rows.flatMap { ($0.line == nil ? [] : [$0]) + found(in: $0.children ?? []) }
        }
        return found(in: rows)
    }

    /// While a row glows with a change: the agent that made it, and what the row said before.
    public func change(on row: BudgetRow) -> String? {
        guard row.line != nil, let glow = glows.state(of: row.id) else { return nil }
        var was: [String] = []
        if let before = glow.previous {
            for (old, new) in [
                (before.budget, row.budget), (before.actual, row.actual), (before.left, row.left),
            ] where old != new && old != nil {
                was.append(values.budgetMoney(old))
            }
        }
        let words = [glow.agentName, was.isEmpty ? nil : "was " + was.joined(separator: ", ")]
            .compactMap(\.self)
        return words.isEmpty ? nil : words.joined(separator: " · ")
    }

    public func tryAgain() { refresh() }

    private func refresh() {
        reads.refresh("/budgets")
        for id in Set([budget?.id, detailWatch?.id].compactMap(\.self)) {
            reads.refresh("/budgets/\(id)", "/budgets/\(id)/status", "/budgets/\(id)/charts/actual")
        }
    }

    // MARK: Changing

    /// Sends a batch of lines. A refusal names the category, not its path.
    public func save(_ entries: [BudgetEntry], in budget: Budget.ID) async throws {
        try await send(
            .json("PUT", "/budgets/\(budget)/lines", ["lines": .array(entries.map(\.json))]))
        guard self.budget?.id == budget, let period = view?.period else { return }
        // What takes the next change back is worked out from the versions there are, and the table
        // takes no new figures while the next amount is open. So both are read before this is done.
        async let newDetail = client.get(Self.detail(of: budget), as: BudgetDetail.self)
        async let newStatus = client.get(
            Self.status(of: budget, in: period), as: BudgetStatus.self)
        let (detail, status) = (try? await newDetail, try? await newStatus)
        // The person may have gone to another budget or period.
        guard self.budget?.id == budget, view?.period == period else { return }
        if let detail { self.detail = detail }
        if let status { (self.status, statusPeriod) = (status, period) }
        makeRows()
        onChange()
    }

    private static func status(of budget: Budget.ID, in period: String) -> APIRequest {
        .get("/budgets/\(budget)/status", query: [("period", period)])
    }

    private static func detail(of budget: Budget.ID) -> APIRequest {
        .get("/budgets/\(budget)", query: [("history", "true")])
    }

    public enum Change: Sendable {
        case activate, archive
        case restore(name: String?)
        case rename(String)
    }

    public func change(_ budget: Budget.ID, _ change: Change) async throws {
        var body: [String: JSONValue] = [:]
        switch change {
        case .activate: body["active"] = true
        case .archive: body["archived"] = true
        case .restore(let name):
            body["archived"] = false
            if let name { body["name"] = .string(name) }
        case .rename(let name): body["name"] = .string(name)
        }
        try await send(.json("PATCH", "/budgets/\(budget)", .object(body)))
    }

    public func delete(_ budget: Budget.ID) async throws {
        try await send(APIRequest(method: "DELETE", path: "/budgets/\(budget)"))
    }

    /// Makes the budget, and shows it.
    public func create(_ form: NewBudgetForm) async throws {
        struct Made: Decodable { let id: String }
        chosen = try await send(form.request).decode(Made.self).id
        applyFrom = .period
    }

    public func suggestions(lookback: Int) async throws -> BudgetSuggestions {
        try await client.get(
            BudgetSuggestions.request(lookback: lookback), as: BudgetSuggestions.self)
    }

    @discardableResult
    private func send(_ request: APIRequest) async throws -> APIAnswer {
        do {
            let answer = try await client.write(request)
            refresh()
            return answer
        } catch PurserError.refused(let status, let code, let message, let wait, let resolution) {
            throw PurserError.refused(
                status: status, code: code, message: BudgetWords.refusal(message, names: names),
                retryAfter: wait, resolution: resolution)
        }
    }
}
