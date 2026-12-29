import Foundation
import Observation
import PurserAPI

/// Spending without its views: the figures of a period, its months and where the money went.
/// Everything it shows is observed.
@MainActor @Observable public final class SpendingPageModel {
    public var query: SpendingQuery {
        didSet {
            guard query != oldValue else { return }
            if query.period != oldValue.period { typed = nil }
            read()
        }
    }
    /// What the search field holds: only rows with it in their name are listed.
    public var search = ""

    private typealias Account = Components.Schemas.AccountOut

    /// What the month chart's answer is about.
    private struct MonthsSubject: Equatable, Sendable {
        let months: [LedgerDay]
        let range: SpendingRange
        let category: String?
    }

    /// Custom dates as they are typed, while their first day is after their last.
    private var typed: (start: LedgerDay, end: LedgerDay)?
    private var open: Set<String> = []

    private let figures = SpendingPart<SpendingScope, SpendingRead>()
    private let months = SpendingPart<MonthsSubject, SpendingSummary>()
    private let offered = SpendingPart<SpendingScope, SpendingSummary>()
    private let payees = SpendingPart<SpendingScope, SpendingSummary>()
    private let earlierPayees = SpendingPart<SpendingScope, SpendingSummary>()
    private var children: [String: SpendingPart<SpendingScope, SpendingSummary>] = [:]
    /// Whether there is any spending at all, in any period.
    private let anything = SpendingPart<Bool, SpendingSummary>()
    private let accountList = SpendingPart<Bool, [Account]>()
    private let categoryList = SpendingPart<Bool, [Account]>()

    @ObservationIgnored private let session: AppSession
    @ObservationIgnored private let reads: Reads
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var isPaused = false

    /// Nil without a server, when there is no page to show.
    public init?(query: SpendingQuery = SpendingQuery(), session: AppSession) {
        guard let reads = session.reads else { return nil }
        self.query = query
        self.session = session
        self.reads = reads
    }

    isolated deinit { following?.cancel() }

    // MARK: Reading

    /// Reads the page, once.
    public func start() {
        guard !hasStarted else { return }
        hasStarted = true
        anything.read(.anySpending, about: true, from: reads)
        accountList.read(
            .get(
                "/accounts", query: [("include_hidden", "true"), ("include_closed", "true")]),
            about: true, from: reads)
        categoryList.read(.get("/categories"), about: true, from: reads)
        following = Task { [weak self, session] in
            // The day moves at midnight, the household's and not the Mac's.
            for await _ in Observations({ session.today }) { self?.read() }
        }
    }

    public func pause() { setPaused(true) }
    public func resume() { setPaused(false) }

    private func setPaused(_ on: Bool) {
        isPaused = on
        for part in [offered, payees, earlierPayees] + Array(children.values) {
            part.isPaused = on
        }
        figures.isPaused = on
        months.isPaused = on
        anything.isPaused = on
        accountList.isPaused = on
        categoryList.isPaused = on
    }

    /// Asks again for what could not be read.
    public func tryAgain() {
        reads.refresh("/charts/spending", "/spending/summary", "/clock")
    }

    private var scope: SpendingScope? {
        range.map { SpendingScope(range: $0, accounts: query.accounts) }
    }

    private func read() {
        // Nothing is asked for a month that may be the wrong one: it waits for the server's day.
        guard hasStarted, let scope else { return }
        let range = scope.range
        figures.read(.spending(scope), about: scope, from: reads)
        let months = range.chartMonths
        self.months.read(
            .months(months, through: range.end, of: query.category, query.accounts),
            about: MonthsSubject(months: months, range: range, category: query.category),
            from: reads)
        offered.read(
            .categories(
                from: months.first ?? range.start, through: range.end, query.accounts),
            about: scope, from: reads)
        // Only for the person who looks at them, and kept from then on.
        if query.view == .payees || payees.answer != nil {
            payees.read(
                .payees(
                    from: range.start, through: range.end, limit: SpendingSummary.mostPayees,
                    query.accounts), about: scope, from: reads)
            if let previous = range.previous {
                // As many as there can be, so that most payees find their earlier total.
                earlierPayees.read(
                    .payees(
                        from: previous.lowerBound, through: previous.upperBound,
                        limit: SpendingSummary.mostGroups, query.accounts), about: scope,
                    from: reads)
            }
        }
        for path in open { readChildren(of: path, scope) }
    }

    private func readChildren(of path: String, _ scope: SpendingScope) {
        let part = children[path] ?? SpendingPart()
        part.isPaused = isPaused
        children[path] = part
        part.read(
            .categories(
                from: scope.range.start, through: scope.range.end, under: path, scope.accounts),
            about: scope, from: reads)
    }

    /// A category was opened in the table: reads what is under it.
    public func open(_ path: String) {
        guard open.insert(path).inserted, let scope else { return }
        readChildren(of: path, scope)
    }

    public func close(_ path: String) {
        guard open.remove(path) != nil else { return }
        children[path] = nil
    }

    // MARK: The period

    /// Nil until the server has said what day it is.
    public var range: SpendingRange? { session.today.map { query.period.range(today: $0) } }

    /// `December 1 to 13, 2026`
    public var periodWords: String? {
        range.map { session.values.period($0.start, $0.end) }
    }

    /// Custom dates start as the days on screen.
    public func choose(_ period: SpendingPeriod) { query.period = period }

    public func chooseCustomDates() {
        guard !query.period.isCustom, let range else { return }
        query.period = .custom(range.start, range.end)
    }

    public func chooseMonth(of day: LedgerDay) {
        guard let today = session.today else { return }
        query.period = .month(of: day, today: today)
    }

    /// The two fields of custom dates. A first day after the last stays in the fields, and nothing
    /// is read for it.
    public var customDates: (start: LedgerDay, end: LedgerDay)? {
        guard case .custom(let start, let end) = query.period else { return nil }
        return typed ?? (start, end)
    }

    public func setCustomDates(from start: LedgerDay, to end: LedgerDay) {
        guard let period = SpendingPeriod.custom(from: start, to: end) else {
            typed = (start, end)
            return
        }
        typed = nil
        query.period = period
    }

    public var datesProblem: String? {
        typed == nil ? nil : "The first day is after the last day."
    }

    public func step(forward: Bool) -> SpendingPeriod? {
        guard let today = session.today else { return nil }
        return range?.step(forward: forward, today: today)
    }

    // MARK: Figures

    private func previousName(_ range: SpendingRange) -> String {
        guard let previous = range.previous, let today = session.today else {
            return "the period before"
        }
        return session.values.previousPeriod(
            previous.lowerBound, previous.upperBound, today: today)
    }

    /// Nothing was ever spent on a category: the page has nothing to add up in any period.
    public var isEmpty: Bool { anything.answer?.value.groupCount == 0 }

    public var tiles: [ChartTile] {
        guard let (scope, read) = figures.answer else { return [] }
        return SpendingFigures.tiles(
            read, previousName: previousName(scope.range), values: session.values)
    }

    public var adjustments: String? {
        figures.answer.flatMap { SpendingFigures.adjustments($0.value, values: session.values) }
    }

    /// The figures on screen are those of an earlier choice.
    public var figuresAreStale: Bool { figures.isStale }

    /// Why something on screen is missing or old, in one sentence.
    public var problem: String? {
        var failed: [(what: String, error: PurserError)] = []
        func note(_ what: String, _ error: PurserError?) {
            if let error { failed.append((what, error)) }
        }
        note("income and spending", figures.problem)
        note("spending by month", months.problem)
        if query.view == .payees { note("spending by payee", payees.problem) }
        guard let first = failed.first else { return nil }
        // One reason is said once.
        let what = failed.count > 1 ? "spending" : first.what
        return "Could not load \(what): \(ErrorWords(first.error).sentence)"
    }

    // MARK: Month by month

    public var chart: (any ChartModel)? { monthsModel }

    private var monthsModel: SpendingMonths? {
        months.answer.map { subject, read in
            SpendingMonths(
                read, months: subject.months, category: subject.category.map(name),
                range: subject.range, values: session.values)
        }
    }

    public var chartIsStale: Bool { months.isStale }

    public struct Category: Hashable, Sendable, Identifiable {
        public let id: String
        public let name: String
    }

    /// The categories with spending in the chart's months, and the chosen one even without any.
    public var chartCategories: [Category] {
        let groups = offered.answer?.value.groups ?? []
        let found = groups.map { Category(id: $0.key, name: $0.name) }
        guard let chosen = query.category, !found.contains(where: { $0.id == chosen }) else {
            return found
        }
        return [Category(id: chosen, name: name(chosen))] + found
    }

    private func name(_ path: String) -> String {
        offered.answer?.value.groups.first { $0.key == path }?.name
            ?? PathNames(categoryList.answer?.value ?? []).name(path)
    }

    // MARK: Where it went

    public var rows: [SpendingRow] { rows(of: query.view) }

    /// The rows of either view, with what is searched for.
    public func rows(of view: SpendingView) -> [SpendingRow] {
        SpendingRows.matching(search, in: allRows(of: view))
    }

    private func allRows(of view: SpendingView) -> [SpendingRow] {
        switch view {
        case .categories:
            guard let (scope, read) = figures.answer else { return [] }
            return maker(scope).categories(read) { path in
                guard let part = children[path] else { return .loading }
                // What is under a category goes with the figures above it, never with others.
                if let answer = part.answer, answer.subject == scope {
                    return .read(answer.value.groups)
                }
                return part.problem.map { .failed(ErrorWords($0).sentence) } ?? .loading
            }
        case .payees:
            guard let (scope, read) = payees.answer else { return [] }
            let before = earlierPayees.answer.flatMap { $0.subject == scope ? $0.value : nil }
            return maker(scope).payees(read, before: before)
        }
    }

    private func maker(_ scope: SpendingScope) -> SpendingRows {
        SpendingRows(values: session.values, previousName: previousName(scope.range))
    }

    /// Whether the view's rows are those of an earlier choice.
    public func isStale(_ view: SpendingView) -> Bool {
        view == .categories ? figures.isStale : payees.isStale
    }

    /// Why the view has no rows. Nil while they are on their way, or could not be read.
    public func emptyWords(of view: SpendingView) -> String? {
        let hasRead = view == .categories ? figures.answer != nil : payees.answer != nil
        guard hasRead, rows(of: view).isEmpty else { return nil }
        if allRows(of: view).isEmpty { return SpendingRows.nothing }
        return view == .categories ? "No categories match." : "No payees match."
    }

    /// Under the payees: how many more there are than are listed.
    public var leftOut: String? {
        payees.answer.flatMap { SpendingRows.leftOut($0.value, session.values) }
    }

    /// The transactions a row adds up, or nil for a row that leads nowhere.
    public func transactions(of row: SpendingRow) -> Route? {
        let isPayees = if case .payee = row.kind { true } else { query.view == .payees }
        guard let scope = isPayees ? payees.answer?.subject : figures.answer?.subject else {
            return nil
        }
        var filters = TransactionFilters(
            rows: RegisterFilters(
                dates: DayRange(start: scope.range.start, end: scope.range.end)),
            accounts: scope.accounts)
        switch row.kind {
        case .category(let path): filters.category = path
        case .total: filters.category = SpendingSummary.expenses
        case .payee(let name?): filters.payee = name
        case .payee(nil), .own, .note: return nil
        }
        return .transactions(matching: filters)
    }

    // MARK: Accounts

    /// Every account a filter can name, closed ones too.
    public var accounts: [AccountFilter.Account] {
        AccountFilter.Account.list(accountList.answer?.value ?? [])
    }

    // MARK: For the agent

    /// The month chart, as the web names it.
    public var chartAnchor: AgentAnchor? {
        guard let (subject, _) = months.answer, let first = subject.months.first else {
            return nil
        }
        let what = subject.category.map(name) ?? SpendingMonths.all
        let span = SpendingMonths.span(subject.months, session.values) ?? ""
        return AgentAnchor(
            label: "Chart · \(what) by month · \(span)",
            anchor: Self.chart(subject.category, first, subject.range.end, what))
    }

    /// A category is asked about as its part of the spending chart, a payee as the transactions
    /// it adds up: the server knows no other words for them.
    public func anchor(of row: SpendingRow) -> AgentAnchor? {
        switch row.kind {
        case .category, .total:
            guard let range = figures.answer?.subject.range else { return nil }
            var category: String?
            if case .category(let path) = row.kind { category = path }
            let what = category == nil ? SpendingMonths.all : row.name
            return AgentAnchor(
                label: "\(what) · \(session.values.period(range.start, range.end))",
                anchor: Self.chart(category, range.start, range.end, what))
        case .payee(_?):
            guard case .transactionsMatching(let filters)? = transactions(of: row) else {
                return nil
            }
            return .page(
                .transactionsMatching(filters), title: row.name,
                filters: filters.described(order: RegisterOrder()))
        case .payee(nil), .own, .note: return nil
        }
    }

    private static func chart(
        _ category: String?, _ start: LedgerDay, _ end: LedgerDay, _ what: String
    ) -> JSONValue {
        var anchor: [String: JSONValue] = [
            "kind": "chart", "chart": "spending",
            "range": ["start": .string(start.iso), "end": .string(end.iso)],
            "series": [.string(what)],
        ]
        if let category { anchor["category"] = .string(category) }
        return .object(anchor)
    }
}
