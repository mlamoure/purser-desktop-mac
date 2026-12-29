import Foundation
import Observation
import PurserAPI

/// The holdings of every account, of a group of them or of one, without their views. Everything it
/// shows is observed.
@MainActor @Observable public final class HoldingsModel {
    /// The account whose page this is. Nil for Investments.
    public let account: String?
    public let choices: InvestmentChoices
    /// What the search field holds: only holdings with it in their symbol or name are listed.
    public var search = ""
    /// The columns on screen, which decide what the server is asked for.
    public var columns = Set(HoldingColumnSet.simple.columns) {
        didSet { if columns != oldValue { read() } }
    }

    typealias Position = Components.Schemas.PositionOut

    private struct Asked: Equatable, Sendable {
        let scope: InvestmentScope
        let period: InvestmentPeriod
        let asOf: LedgerDay?
    }

    private let portfolio = SpendingPart<Asked, PortfolioRead>()
    private let value = SpendingPart<Asked, PerfRead>()
    private let positions = SpendingPart<Bool, [Position]>()
    private let info = SpendingPart<Bool, Components.Schemas.AccountOut>()
    private var lots: [String: SpendingPart<Bool, LotsRead>] = [:]
    /// A remembered group that no account is in any more.
    private var unused: String?

    /// Holdings and lots that changed begin to glow, or stop: `change(on:)` has other words then.
    @ObservationIgnored public var onGlow: ((Set<HoldingsRow.ID>, _ isLit: Bool) -> Void)?
    @ObservationIgnored private let glow = RowGlow<HoldingsRow>()
    @ObservationIgnored private var notices: Watch?
    /// The figures that were compared last, with the question they answer.
    @ObservationIgnored private var compared:
        (about: APIRequest, lots: Set<String>, rows: [HoldingsRow])?

    @ObservationIgnored let session: AppSession
    @ObservationIgnored private let reads: Reads
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var isPaused = false

    /// Nil without a server, when there is no page to show.
    public init?(account: String? = nil, choices: InvestmentChoices, session: AppSession) {
        guard let reads = session.reads else { return nil }
        self.account = account
        self.choices = choices
        self.session = session
        self.reads = reads
    }

    isolated deinit { following?.cancel() }

    // MARK: Reading

    /// Reads the page, once.
    public func start() {
        guard !hasStarted else { return }
        hasStarted = true
        glow.follow { [weak self] in self?.onGlow?($0, $1) }
        notices = reads.onChange { [weak self] in self?.expect($0) }
        read()
        struct Seen: Equatable, Sendable {
            let scope: InvestmentScope
            let grouping: HoldingsGrouping
            let period: InvestmentPeriod
            let asOf: LedgerDay?
            let benchmarks: [String]?
            let groups: [String]
        }
        following = Task { [weak self, choices] in
            for await _ in Observations({ [weak self] in
                Seen(
                    scope: self?.scope ?? .all, grouping: choices.grouping,
                    period: choices.period, asOf: choices.asOf, benchmarks: choices.benchmarks,
                    groups: self?.groups ?? [])
            }) {
                guard let self else { return }
                forgetUnusedGroup()
                read()
            }
        }
    }

    public func pause() { setPaused(true) }
    public func resume() { setPaused(false) }

    private func setPaused(_ on: Bool) {
        isPaused = on
        portfolio.isPaused = on
        value.isPaused = on
        positions.isPaused = on
        info.isPaused = on
        on ? notices?.pause() : notices?.resume()
        for part in lots.values { part.isPaused = on }
    }

    /// Asks again for what could not be read.
    public func tryAgain() {
        reads.refresh("/holdings/portfolio", "/investments/performance")
        for position in lots.keys { reads.refresh("/positions/\(position)/lots") }
    }

    /// A group with no open account is not asked for: it reads as every account.
    public var scope: InvestmentScope {
        if let account { return .account(account) }
        guard let group = choices.group, group != unused else { return .all }
        return .group(group)
    }

    private func forgetUnusedGroup() {
        guard account == nil, let group = choices.group, group != unused, !portfolio.isStale,
            portfolio.answer?.subject.scope == .group(group), !groups.contains(group)
        else { return }
        unused = group
    }

    public var showsPeriod: Bool { columns.contains(where: \.needsPeriod) }

    private func read() {
        guard hasStarted else { return }
        let asked = Asked(scope: scope, period: choices.period, asOf: choices.asOf)
        portfolio.read(
            .portfolio(
                asked.scope, grouping: choices.grouping,
                period: showsPeriod ? asked.period : nil, benchmarks: choices.benchmarks,
                asOf: asked.asOf), about: asked, from: reads)
        if let account {
            info.read(.get("/accounts/\(account)"), about: true, from: reads)
            positions.read(
                .get("/accounts/\(account)/positions", query: [("include_closed", "true")]),
                about: true, from: reads)
        } else {
            value.read(
                .performance(
                    asked.scope, period: asked.period, benchmarks: choices.benchmarks,
                    asOf: asked.asOf), about: asked, from: reads)
        }
        for position in lots.keys { readLots(of: position) }
    }

    private func readLots(of position: String) {
        let part = lots[position] ?? SpendingPart()
        part.isPaused = isPaused
        lots[position] = part
        // A lot's own return since it was bought: there is nothing to compare it with here.
        let returns =
            columns.contains(.yourReturn) ? [("returns", "true"), ("benchmark", "none")] : []
        part.read(
            .get("/positions/\(position)/lots", query: [("limit", "200")] + returns), about: true,
            from: reads)
    }

    /// A holding was opened in the table: reads its lots.
    public func open(_ position: String) {
        if lots[position] == nil { readLots(of: position) }
    }

    public func close(_ position: String) { lots[position] = nil }

    // MARK: What changed a moment ago

    /// Compares the figures with the last answer to the same question. The table shows them first.
    public func compare() {
        guard let request = portfolio.answered, let all = maker("")?.rows() else { return }
        let rows = all.flatMap(\.figured)
        let read = Set(lots.filter { $0.value.answer != nil }.keys)
        let before = compared
        compared = (request, read, rows)
        guard let before, before.about == request else { return glow.clear() }
        // The lots of a holding that was opened just now are not new.
        let opened = rows.filter { row in
            row.kind != .holding && row.position.map { !before.lots.contains($0) } == true
        }
        glow.apply(old: before.rows + opened, new: rows, notice: nil) { $0.differs(from: $1) }
    }

    /// While a row glows with a change: the agent that made it, and what the row said before.
    public func change(on row: HoldingsRow) -> String? {
        glow.state(of: row.id)?.words(now: row)
    }

    /// A notice names positions and lots, and the table's lines have names of their own.
    private func expect(_ notice: ChangeNotice) {
        let rows = compared?.rows ?? []
        let named = Set(notice.rows.map { $0.id.lowercased() })
        let lines = rows.filter { row in
            row.recordID.map { named.contains($0.lowercased()) } ?? false
        }
        if lines.isEmpty, !notice.isBulk { return }
        glow.expect(
            ChangeNotice(
                rows: lines.map { ChangedRow(type: "position", id: $0.id) },
                agentName: notice.agentName, isBulk: notice.isBulk), in: rows)
    }

    // MARK: Positions entered in Purser

    /// The holdings are the person's own to enter: no bank reports them.
    public var canEdit: Bool {
        guard let info = info.answer?.value else { return false }
        return info.holdingsSource?.value1 == .manual && info.closedAt == nil
            && session.person?.canWrite == true
    }

    public var isAccountClosed: Bool { info.answer?.value.closedAt != nil }

    /// What a sale of it would bring can be estimated: only a taxable account has gains to tax.
    public func canEstimateSale(of row: HoldingsRow) -> Bool {
        guard row.kind == .holding, row.symbol != nil, let account = row.account else {
            return false
        }
        return portfolio.answer?.value.accounts.contains {
            $0.accountId == account && $0.taxTreatment.value1 == .taxable
        } == true
    }

    /// The position of a row, for its forms.
    public func editable(_ row: HoldingsRow) -> EditablePosition? {
        guard canEdit, let position = row.position else { return nil }
        return positions.answer?.value.first { $0.id == position }.map(EditablePosition.init)
    }

    /// Closes a position, and reads again what that changes.
    public func close(_ position: EditablePosition) async throws {
        guard let client = session.client else { return }
        _ = try await client.write(position.closing)
        PositionForm.refresh(reads, account: position.account, position: position.id)
    }

    // MARK: What is on screen

    /// The groups that have accounts, by the server's names. A choice between them is offered only
    /// when there are several.
    public var groups: [String] {
        (portfolio.answer?.value.groups ?? []).compactMap { $0.value1?.rawValue ?? $0.value2 }
    }

    /// `Brokerage accounts`, and in the menu `Brokerage`.
    public func name(ofGroup group: String?) -> String {
        group.map { "\(session.values.choice(.investmentGroup, $0)) accounts" } ?? "All accounts"
    }

    public var hasRead: Bool { portfolio.answer != nil }
    public var isStale: Bool { portfolio.isStale }
    /// The day the figures are of.
    public var day: LedgerDay? {
        choices.asOf ?? portfolio.answer.flatMap { LedgerDay($0.value.asOf) }
    }

    /// `3 accounts`
    public var subtitle: String? {
        guard account == nil, let read = portfolio.answer?.value else { return nil }
        return session.values.count(read.accounts.count, "account", "accounts")
    }

    /// There is no brokerage account at all.
    public var isEmpty: Bool {
        guard account == nil, let read = portfolio.answer?.value else { return false }
        return read.accounts.isEmpty && read.groups.isEmpty
    }

    public var problem: String? {
        portfolio.problem.map { "Could not load the holdings: \(ErrorWords($0).sentence)" }
    }

    /// The symbol that the comparison column names.
    public var benchmark: String? { portfolio.answer?.value.benchmark?.symbol }

    private struct ChartSource: Equatable {
        let asked: Asked
        let read: PerfRead
        let words: WordsOf
    }
    @ObservationIgnored private let lastChart = LastMade<ChartSource, ValueChart>()

    public var chart: (any ChartModel)? {
        value.answer.map { asked, read in
            let values = session.values
            let source = ChartSource(asked: asked, read: read, words: WordsOf(values))
            return lastChart.from(source) {
                ValueChart(read, period: asked.period, asOf: asked.asOf != nil, values: values)
            }
        }
    }

    public var chartIsStale: Bool { value.isStale }

    public var chartProblem: String? {
        value.problem.map { "Could not load the value: \(ErrorWords($0).sentence)" }
    }

    /// Securities, cash and what they come to, for each currency.
    public var tiles: [ChartTile] {
        guard let read = portfolio.answer?.value else { return [] }
        let values = session.values
        if let account = read.accounts.first, self.account != nil {
            let cells = HoldingCells(currency: account.currency, benchmark: nil, values: values)
            let gain = cells.gain(account.unrealizedGain, percent: account.gainPct)
            return [
                ChartTile(label: "Securities", value: cells.money(account.marketValue).text),
                ChartTile(
                    label: "Total gain",
                    value: [gain.text, gain.detail].compactMap(\.self).joined(separator: " "),
                    tone: gain.tone, detail: "on shares with a known cost"),
                ChartTile(label: "Cash", value: cells.money(account.cash).text),
            ]
        }
        return read.totals.flatMap { total in
            let suffix = read.totals.count > 1 ? " (\(total.currency))" : ""
            return [
                ("Securities", total.marketValue), ("Cash", total.cash), ("Total", total.total),
            ].map {
                ChartTile(
                    label: $0 + suffix, value: values.money(Money($1), currency: total.currency))
            }
        }
    }

    /// `1 holding with a stale price. 1 holding with no price.`
    public var priceNotice: String? {
        guard account == nil, let read = portfolio.answer?.value else { return nil }
        func words(_ count: Int, _ what: String) -> String? {
            count > 0
                ? "\(session.values.count(count, "holding", "holdings")) with \(what)." : nil
        }
        let found = [words(read.stalePrice, "a stale price"), words(read.noPrice, "no price")]
            .compactMap(\.self)
        return found.isEmpty ? nil : found.joined(separator: " ")
    }

    private var shown: HoldingsRows.Shown {
        var group: String?
        if case .group(let name) = scope { group = name }
        return HoldingsRows.Shown(
            group: group, columns: .of(columns), period: showsPeriod ? choices.period : nil,
            benchmarks: choices.benchmarks, asOf: choices.asOf)
    }

    private func maker(_ search: String) -> HoldingsRows? {
        guard let read = portfolio.answer?.value else { return nil }
        // A position of an account that holds nothing any more is listed only as sold.
        let held = Set(
            read.accounts.flatMap(\.lines).filter { Money($0.quantity)?.isZero == false }
                .map(\.symbol))
        var sold = Set<String>()
        let gone = (positions.answer?.value ?? []).filter {
            !held.contains($0.symbol) && sold.insert($0.symbol).inserted
        }
        return HoldingsRows(
            read: read, isAccountPage: account != nil, search: search, shown: shown,
            values: session.values,
            lots: { [lots] position in
                guard let part = lots[position] else { return .loading }
                if let answer = part.answer { return .read(answer.value) }
                return part.problem.map { .failed(ErrorWords($0).sentence) } ?? .loading
            }, sold: gone)
    }

    public var rows: [HoldingsRow] { maker(search)?.rows() ?? [] }

    /// Why there are no rows. Nil while they are on their way.
    public var emptyWords: String? {
        guard hasRead else { return problem }
        if isEmpty { return "No brokerage accounts yet." }
        return rows.isEmpty ? "No holding matches." : nil
    }

    /// What the page shows, for a question to the agent.
    public var filters: JSONValue {
        var filters: [String: JSONValue] = [
            "tab": "holdings", "columns": .string(shown.columns?.rawValue ?? "custom"),
            "period": .string(choices.period.rawValue),
        ]
        if account == nil { filters["group_by"] = .string(choices.grouping.rawValue) }
        if let group = shown.group { filters["group"] = .string(group) }
        if let asOf = choices.asOf { filters["as_of"] = .string(asOf.iso) }
        return .object(filters)
    }

    /// The value chart, as the web names it.
    public var chartAnchor: AgentAnchor? {
        guard let period = value.answer?.value.period else { return nil }
        var anchor: [String: JSONValue] = [
            "kind": "chart", "chart": "investment_performance", "mode": "value",
            "range": ["start": .string(period.start), "end": .string(period.end)],
            "series": ["value", "starting value plus money added"], "benchmark": [],
        ]
        if case .group(let group) = scope { anchor["group"] = .string(group) }
        return AgentAnchor(label: "Chart · Investments value", anchor: .object(anchor))
    }
}
