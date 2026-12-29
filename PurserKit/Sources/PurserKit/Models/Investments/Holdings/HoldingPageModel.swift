import Foundation
import Observation
import PurserAPI

/// One holding of one account, without its views: its figures, how it did, its lots, what was
/// realized and what is still to vest. Everything it shows is observed.
@MainActor @Observable public final class HoldingPageModel {
    public let account: String
    public let symbol: String
    /// The period is the one the holdings are looked at with.
    public let choices: InvestmentChoices
    public var mode = HoldingChartMode.growth
    /// Whether the lots that were sold before Purser held them are listed too.
    public var showsClosedLots = false { didSet { if showsClosedLots != oldValue { read() } } }
    /// What this holding is compared with: nil for the server's own choice, empty for nothing.
    public var benchmarks: [String]? { didSet { if benchmarks != oldValue { read() } } }

    typealias Account = Components.Schemas.AccountOut
    typealias Position = Components.Schemas.PositionOut
    private typealias Summary = Components.Schemas.HoldingsSummaryOut

    struct LotsAsked: Equatable, Sendable {
        let position: String
        let withClosed: Bool
        let benchmark: String?
    }

    private let info = SpendingPart<Bool, Account>()
    private let positions = SpendingPart<Bool, [Position]>()
    private let summary = SpendingPart<Bool, Summary>()
    private let feed = SpendingPart<Bool, PortfolioRead>()
    private let everywhere = SpendingPart<Bool, PortfolioRead>()
    private let performance = SpendingPart<InvestmentPeriod, PerfRead?>()
    private let since = SpendingPart<Bool, PerfRead?>()
    private let realized = SpendingPart<Bool, Components.Schemas.RealizedGainsOut>()
    private let awards = SpendingPart<Bool, Vesting.Read>()
    private let prices = SpendingPart<Bool, Components.Schemas.PriceStatusOut>()
    /// The lots, one part for each page of them the server has.
    private var pages: [SpendingPart<LotsAsked, LotsRead>] = [SpendingPart()]
    /// What the rows show while another list of them is on its way.
    private var lastPages: (asked: LotsAsked, pages: [LotsRead])?

    @ObservationIgnored let session: AppSession
    @ObservationIgnored let reads: Reads
    @ObservationIgnored let client: PurserClient
    @ObservationIgnored let changes = HoldingChanges()
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var isPaused = false

    /// Nil without a server, when there is no page to show.
    public init?(
        account: String, symbol: String, choices: InvestmentChoices, session: AppSession
    ) {
        guard let reads = session.reads, let client = session.client else { return nil }
        self.account = account
        // The server knows a symbol by its capitals.
        self.symbol = symbol.trimmingCharacters(in: .whitespaces).uppercased()
        self.choices = choices
        self.session = session
        self.reads = reads
        self.client = client
    }

    isolated deinit { following?.cancel() }

    // MARK: Reading

    /// Reads the page, once.
    public func start() {
        guard !hasStarted else { return }
        hasStarted = true
        changes.start(reads, isPaused: isPaused) { [weak self] in self?.shownNow }
        read()
        struct Seen: Equatable, Sendable {
            let period: InvestmentPeriod
            let position: String?
            let isFed: Bool
            let hasAward: Bool
            let next: [String?]
            let today: LedgerDay?
        }
        following = Task { [weak self, choices, session] in
            for await _ in Observations({ [weak self] in
                Seen(
                    period: choices.period, position: self?.position?.id,
                    isFed: self?.needsFeedLine ?? false, hasAward: self?.award != nil,
                    next: self?.pages.map { $0.answer?.value.nextCursor } ?? [],
                    today: session.today)
            }) {
                guard let self else { return }
                read()
            }
        }
    }

    public func pause() { setPaused(true) }
    public func resume() { setPaused(false) }

    private func setPaused(_ on: Bool) {
        isPaused = on
        info.isPaused = on
        positions.isPaused = on
        summary.isPaused = on
        feed.isPaused = on
        everywhere.isPaused = on
        performance.isPaused = on
        since.isPaused = on
        realized.isPaused = on
        awards.isPaused = on
        prices.isPaused = on
        for page in pages { page.isPaused = on }
        changes.pause(on)
    }

    /// Reads all of it again: after a change, and after something could not be read.
    public func refresh() {
        PositionForm.refresh(reads, account: account, position: position?.id)
    }

    private func read() {
        guard hasStarted else { return }
        let path = "/accounts/\(account)"
        info.read(.get(path), about: true, from: reads)
        summary.read(.get("\(path)/holdings/summary"), about: true, from: reads)
        positions.read(
            .get("\(path)/positions", query: [("include_closed", "true"), ("symbol", symbol)]),
            about: true, from: reads)
        everywhere.read(
            .portfolio(.all, grouping: .holding, period: nil, benchmarks: nil, asOf: nil),
            about: true, from: reads)
        if needsFeedLine {
            feed.read(
                .portfolio(
                    .account(account), grouping: .account, period: nil, benchmarks: nil, asOf: nil),
                about: true, from: reads)
        }
        if position != nil || needsFeedLine {
            let scope = InvestmentScope.account(account)
            performance.read(
                .performance(
                    scope, symbol: symbol, period: choices.period, benchmarks: benchmarks),
                about: choices.period, from: reads)
            since.read(
                .performance(
                    scope, symbol: symbol, period: .all, benchmarks: benchmarks, chart: false),
                about: true, from: reads)
            prices.read(.get("/prices/status"), about: true, from: reads)
        }
        if let position {
            readLots(of: position.id)
            if let year = session.today?.year {
                realized.read(
                    .get(
                        "\(path)/realized-gains",
                        query: [("year", String(year)), ("symbol", symbol)]),
                    about: true, from: reads)
            }
        }
        if award != nil {
            awards.read(
                .get(
                    "\(path)/awards",
                    query: [
                        ("symbol", symbol), ("include_vests", "true"), ("include_zero", "true"),
                    ]), about: true, from: reads)
        }
    }

    /// Every page of the lots, one after another.
    private func readLots(of position: String) {
        let asked = LotsAsked(
            position: position, withClosed: showsClosedLots, benchmark: benchmark)
        var query = [("show_closed", asked.withClosed ? "true" : "false"), ("returns", "true")]
        if let benchmark { query.append(("benchmark", benchmark)) }
        if let lots { lastPages = lots }
        var index = 0
        var cursor: String?
        while true {
            if pages.count == index { pages.append(SpendingPart()) }
            let page = pages[index]
            page.isPaused = isPaused
            page.read(
                .get(
                    "/positions/\(position)/lots",
                    query: (cursor.map { [("cursor", $0)] } ?? []) + query),
                about: asked, from: reads)
            index += 1
            guard !page.isStale, page.answer?.subject == asked,
                let next = page.answer?.value.nextCursor
            else { break }
            cursor = next
        }
        if pages.count > index { pages.removeSubrange(index...) }
    }

    /// Every page of one list, once all of them are here.
    var lots: (asked: LotsAsked, pages: [LotsRead])? {
        guard let asked = pages.first?.answer?.subject,
            pages.allSatisfy({ !$0.isStale && $0.answer?.subject == asked }),
            pages.last?.answer?.value.nextCursor == nil
        else { return nil }
        return (asked, pages.compactMap { $0.answer?.value })
    }

    // MARK: What it is

    private var values: Values { session.values }

    /// What is held now, or else what was.
    var position: Position? {
        guard let all = positions.answer?.value else { return nil }
        return all.first { $0.closedAt == nil } ?? all.last
    }

    private var award: Components.Schemas.UnvestedOut? {
        summary.answer?.value.unvested?.first { $0.symbol == symbol }
    }

    /// The bank says what is held.
    public var isFed: Bool { info.answer?.value.holdingsSource?.value1 == .feed }
    /// Its gains are taxed, so what a sale would bring can be estimated.
    public var canEstimateSale: Bool {
        anchor != nil && info.answer?.value.taxTreatment?.value1 == .taxable
    }
    public var isAccountClosed: Bool { info.answer?.value.closedAt != nil }
    /// Positions of this account are the person's own to enter.
    public var canAddPosition: Bool {
        info.answer?.value._type == "brokerage" && !isFed && !isAccountClosed
            && session.person?.canWrite == true
    }
    /// The position can be changed here.
    public var canEdit: Bool {
        canAddPosition && position != nil && position?.closedAt == nil
    }

    /// A holding the bank reports that Purser has no position for.
    private var needsFeedLine: Bool {
        isFed && positions.answer != nil && summary.answer != nil && position == nil
            && award == nil
    }

    private var feedAccount: PortfolioAccount? { feed.answer?.value.accounts.first }
    private var feedLine: PortfolioLine? { feedAccount?.lines.first { $0.symbol == symbol } }

    public var currency: String { info.answer?.value.currency ?? Values.unknownCurrency }
    private var provider: String {
        info.answer?.value.feedProvider.map { values.choice(.bankProvider, $0) } ?? "the feed"
    }

    /// Why there is no page: words in place of it. Nil while it is being read and when there is
    /// one.
    public var emptyWords: String? {
        if let account = info.answer?.value, account._type != "brokerage" {
            return "This account holds no investments."
        }
        if let problem = [info.problem, summary.problem, positions.problem, feed.problem]
            .compactMap(\.self).first, !hasRead
        {
            return "Could not load the holding: \(ErrorWords(problem).sentence)"
        }
        guard info.answer != nil, positions.answer != nil, summary.answer != nil else { return nil }
        if position != nil || award != nil || (needsFeedLine && feed.answer == nil) { return nil }
        return feedLine == nil ? "No holding for \(symbol) in this account." : nil
    }

    /// There is a holding to show.
    public var hasRead: Bool {
        info.answer?.value._type == "brokerage"
            && (position != nil || feedLine != nil
                || (positions.answer != nil && summary.answer != nil && award != nil))
    }

    /// The position as it was read last.
    private var held: Components.Schemas.PositionOut? { lots?.pages.first?.position ?? position }

    /// A coin: its price can be a fraction of a cent.
    var isCrypto: Bool {
        held?.kind?.value1 == .crypto || feedLine?.kind?.value1 == .crypto
    }

    public var name: String? { position?.name ?? feedLine?.name }

    /// `Index Brokerage · from SimpleFIN · $258.55 as of Dec 26, 2026`
    public var subtitle: String? {
        guard let info = info.answer?.value else { return nil }
        let source =
            isFed ? info.feedProvider == nil ? nil : "from \(provider)" : "entered in Purser"
        let price = Money(held?.price ?? feedLine?.price ?? (held == nil ? award?.price : nil))
        let day = LedgerDay(
            held?.priceAsOf ?? feedLine?.priceAsOf ?? feedAccount?.asOf
                ?? (held == nil ? award?.priceAsOf : nil) ?? "")
        let quote = price.flatMap { price in
            day.map {
                (isCrypto
                    ? values.coinPrice(price, currency: currency)
                    : values.money(price, currency: currency)) + " as of \(values.day($0))"
            }
        }
        return [info.name, source, quote].compactMap(\.self).joined(separator: " · ")
    }

    /// The other accounts with the same security.
    public var alsoHeldIn: [(account: String, name: String)] {
        guard let read = everywhere.answer?.value else { return [] }
        var seen = Set([account])
        return read.sections.flatMap(\.holdings).filter { $0.symbol == symbol }
            .flatMap(\.accountIds).compactMap { id in
                guard seen.insert(id).inserted else { return nil }
                return read.accounts.first { $0.accountId == id }.map { (id, $0.name) }
            }
    }

    /// Shares, value, cost basis and unrealized gain.
    public var tiles: [ChartTile] {
        guard hasRead else { return [] }
        let figures = HoldingCells(currency: currency, benchmark: nil, values: values)
        func tiles(
            _ quantity: String?, _ value: String?, _ basis: String?, _ gain: String?,
            _ percent: String?, _ source: String?
        ) -> [ChartTile] {
            let gain = figures.gain(gain, percent: percent)
            return [
                ChartTile(label: "Shares", value: values.quantity(quantity)),
                ChartTile(label: "Value", value: figures.money(value).text),
                ChartTile(label: "Cost basis", value: figures.money(basis).text, detail: source),
                ChartTile(
                    label: "Unrealized gain", value: gain.text, tone: gain.tone,
                    detail: gain.detail, detailTone: gain.tone),
            ]
        }
        if let line = feedLine, position == nil {
            return tiles(
                line.quantity, line.marketValue, line.costBasis, line.unrealizedGain, line.gainPct,
                nil)
        }
        guard let held = lots?.pages.first?.position ?? position else {
            return tiles("0", "0", "0", nil, nil, nil)
        }
        let owns = Money(held.quantity).map { !$0.isZero && !$0.isNegative } ?? false
        let source: String? =
            !isFed || !owns
            ? nil
            : held.costSource == "lots"
                ? "from your lots" : held.costSource == "feed" ? "from \(provider)" : nil
        return tiles(
            held.quantity, held.marketValue, held.costBasis, held.unrealizedGain, held.gainPct,
            source)
    }

    /// The holding, for a question to the agent. Nil for one that is no longer held.
    public var anchor: AgentAnchor? {
        let quantity = Money(lots?.pages.first?.position.quantity ?? position?.quantity)
        let owns =
            position?.closedAt == nil && quantity.map { !$0.isZero && !$0.isNegative } == true
        guard owns || feedLine != nil, let name = info.answer?.value.name else { return nil }
        return AgentAnchor(
            label: "Holding · \(symbol) in \(name)",
            anchor: [
                "kind": "holding", "symbol": .string(symbol), "account_id": .string(account),
            ])
    }

    /// What the page asks the agent for when the broker's lots were never captured.
    public static let captureRequest =
        "Capture this holding's lots from my broker's lot list (upsert_lots)."

    // MARK: How it did

    /// There is a performance section at all.
    public var showsPerformance: Bool { position != nil || feedLine != nil }

    /// Not held in this period, or why it could not be read.
    public var performanceWords: String? {
        if let answer = performance.answer { return answer.value == nil ? Self.notHeld : nil }
        guard let problem = performance.problem else { return nil }
        return problem.isNotHeld
            ? Self.notHeld
            : "Could not load the holding's performance: \(ErrorWords(problem).sentence)"
    }

    private static let notHeld = "Not held in this period."

    public var performanceIsStale: Bool { performance.isStale }

    /// Nothing is drawn of a period in which it was not held.
    private var shown: (period: InvestmentPeriod, read: PerfRead)? {
        if performance.isStale, performance.problem != nil { return nil }
        return performance.answer.flatMap { answer in answer.value.map { (answer.subject, $0) } }
    }

    private struct ChartSource: Equatable {
        let read: PerfRead
        let mode: HoldingChartMode
        let isCrypto: Bool
        let currency: String
        let words: WordsOf
    }
    @ObservationIgnored private let lastChart = LastMade<ChartSource, HoldingChart>()

    public var chart: (any ChartModel)? {
        shown.map { shown in
            let source = ChartSource(
                read: shown.read, mode: mode, isCrypto: isCrypto, currency: currency,
                words: WordsOf(values))
            return lastChart.from(source) {
                HoldingChart(
                    shown.read, mode: mode, symbol: symbol, isCrypto: isCrypto, currency: currency,
                    values: values)
            }
        }
    }

    /// The security, what it is compared with, the person's own gain, and since it was first held.
    public var performanceTiles: [ChartTile] {
        guard let (period, read) = shown, let holding = read.holding else { return [] }
        func rate(_ rate: PerfRate?, _ reason: String? = nil) -> (String, ChartTone) {
            guard let value = Money(rate?.value) else {
                return (values.reason(rate?.reason ?? reason), .secondary)
            }
            return (values.rate(rate), value.tone)
        }
        func amount(_ text: String?, _ sign: Values.SignStyle = .automatic) -> String {
            values.money(Money(text), currency: currency, sign: sign)
        }
        let own = rate(holding.securityReturn)
        var tiles = [
            ChartTile(
                label: "\(symbol), \(values.label(period, of: read.period))", value: own.0,
                tone: own.1, detail: "price and dividends together")
        ]
        if let benchmark = read.benchmarks.first {
            let found = rate(holding.benchmarkReturn, benchmark.reason)
            let points = Money(holding.securityVsBenchmarkPoints)
            tiles.append(
                ChartTile(
                    label: values.benchmark(benchmark.symbol), value: found.0,
                    tone: found.1 == .secondary ? .secondary : .plain,
                    detail: points.map(ahead) ?? (benchmark.priceOnly == true ? "price only" : nil),
                    detailTone: points?.tone ?? .secondary))
        } else {
            tiles.append(
                ChartTile(
                    label: "Against the market", value: Values.missing, tone: .secondary,
                    detail: "add something to compare with"))
        }
        let added = Money(holding.moneyAdded)
        tiles.append(
            ChartTile(
                label: "Your gain on it", value: amount(holding.gainOnIt, .always),
                tone: Money(holding.gainOnIt)?.tone ?? .plain,
                detail: added.map { added in
                    added.isZero
                        ? "no shares bought or sold"
                        : "after \(amount(added.string, .never)) you "
                            + (added.isNegative ? "took out" : "put in")
                }))
        let first = since.answer?.value
        let ever = first?.holding.map { rate($0._return) }
        tiles.append(
            ChartTile(
                label: "Since you first held it", value: ever?.0 ?? Values.missing,
                tone: ever?.1 ?? .secondary,
                detail: first.flatMap { LedgerDay($0.period.openingDate) }.map { values.day($0) }))
        return tiles
    }

    private func ahead(_ points: Money) -> String {
        if points.isZero { return "level with it" }
        let size = values.quantity(points.isNegative ? points.negated.string : points.string)
        return "\(size) points \(points.isNegative ? "behind" : "ahead")"
    }

    /// `Paid out to cash $41.20`, and what else a feed's figure holds.
    public var paidOut: String? {
        guard let holding = shown?.read.holding else { return nil }
        guard let paid = Money(holding.paidOut) else { return "Paid out to cash: not known." }
        return "Paid out to cash: \(values.money(paid, currency: currency))."
            + (isFed
                ? " Includes differences between your bank's prices and market closes." : "")
    }

    /// What it can be compared with, and what it is.
    public var benchmarkChoices: [(symbol: String, title: String, isOn: Bool)] {
        let chosen = benchmarks ?? shown?.read.benchmarks.map(\.symbol) ?? []
        let known = prices.answer?.value.benchmarks?.map(\.symbol) ?? []
        return (known + chosen.filter { !known.contains($0) }).map {
            ($0, values.benchmark($0), chosen.contains($0))
        }
    }

    /// Two at most, as the server takes them: a third takes the place of the second.
    public func toggleBenchmark(_ symbol: String) {
        var chosen = benchmarks ?? shown?.read.benchmarks.map(\.symbol) ?? []
        if let index = chosen.firstIndex(of: symbol) {
            chosen.remove(at: index)
        } else {
            chosen = chosen.prefix(1) + [symbol]
        }
        benchmarks = chosen
    }

    /// The chart as the web names it to the agent.
    public var chartAnchor: AgentAnchor? {
        guard let period = shown?.read.period else { return nil }
        var anchor: [String: JSONValue] = [
            "kind": "chart", "chart": "investment_performance", "account_id": .string(account),
            "symbol": .string(symbol), "mode": .string(mode.rawValue),
            "range": ["start": .string(period.start), "end": .string(period.end)],
            "series": .array((chart?.series ?? []).reversed().map { .string($0.name) }),
        ]
        if let benchmarks { anchor["benchmark"] = .array(benchmarks.prefix(2).map { .string($0) }) }
        return AgentAnchor(
            label: "Chart · \(symbol) · \(mode.title(values))", anchor: .object(anchor))
    }

    // MARK: Lots

    /// The first of what it is compared with, as the lots are read with it.
    private var benchmark: String? { benchmarks.map { $0.first ?? "none" } }

    private var tables: LotTables {
        LotTables(
            account: account, symbol: symbol, currency: currency,
            benchmark: (lots ?? lastPages)?.asked.benchmark, values: values)
    }

    /// The server has lots to show, or had none: a feed's holding without a position has neither.
    public var hasLots: Bool { position != nil }
    public var lotsAreStale: Bool { lots == nil && lastPages != nil }

    /// Rows while there is no answer yet: none.
    public var lotRows: [FiguresRow<LotColumn>] { tables.lots((lots ?? lastPages)?.pages ?? []) }

    public var closedLotRows: [FiguresRow<ClosedLotColumn>] {
        guard showsClosedLots, let page = (lots ?? lastPages)?.pages.first else { return [] }
        return tables.closed(
            page.closed ?? [], canVoid: !isAccountClosed && session.person?.canWrite == true)
    }

    public var lotsProblem: String? {
        pages.compactMap(\.problem).first.map {
            "Could not load the lots: \(ErrorWords($0).sentence)"
        }
    }

    /// What the lots' returns are beside: the header of that column.
    public var lotBenchmark: String {
        (lots ?? lastPages)?.pages.first?.benchmark.map(values.benchmark) ?? "Benchmark"
    }

    /// `3 open lots, oldest first · broker's lot list captured Dec 20, 2026 (full)`
    public var lotsSubtitle: String? {
        if position == nil { return award == nil ? nil : "0 open lots, oldest first" }
        guard let summary = (lots ?? lastPages)?.pages.first?.summary else { return nil }
        var words = "\(values.count(summary.openLots, "open lot", "open lots")), oldest first"
        if let capture = summary.capture {
            words +=
                " · broker's lot list captured \(values.day(LedgerDay(capture.asOf))) "
                + "(\(capture.completeness))"
        }
        return words
    }

    /// The lots hold more than the broker counts.
    public var overCount: String? {
        guard let over = Money((lots ?? lastPages)?.pages.first?.summary.overCount), !over.isZero,
            !over.isNegative
        else { return nil }
        return "Lots hold \(values.quantity(over.string)) more shares than \(provider) reports: "
            + "a sale not yet captured."
    }

    /// `Realized in 2026`, `Long-term`, `+$1,531.60`… Nil without a sale this year.
    public var realizedGains: (title: String, tiles: [ChartTile], note: String)? {
        guard let read = realized.answer?.value, read.sales > 0 else { return nil }
        let figures = HoldingCells(currency: currency, benchmark: nil, values: values)
        func tile(_ label: String, _ sales: Components.Schemas.SaleGainOut) -> ChartTile {
            let gain = figures.gain(sales.gain)
            return ChartTile(
                label: label,
                value: gain.text + (sales.gain != nil && sales.incomplete ? " (partial)" : ""),
                tone: gain.tone)
        }
        let day = read.sales == 1 ? LedgerDay(read.lastSaleOn ?? "") : nil
        return (
            "Realized in \(read.year)",
            [tile("Long-term", read.longSales), tile("Short-term", read.shortSales)],
            "From \(values.count(read.sales, "sale", "sales"))"
                + (day.map { " (\(values.day($0)))" } ?? "")
        )
    }

    public var realizedProblem: String? {
        realized.problem.map { "Could not load realized gains: \(ErrorWords($0).sentence)" }
    }

    public var vesting: Vesting? {
        awards.answer.flatMap {
            Vesting(
                $0.value, symbol: symbol, currency: currency, today: session.today, values: values)
        }
    }

    public var vestingProblem: String? {
        awards.problem.map { "Could not load vesting: \(ErrorWords($0).sentence)" }
    }
}

extension PurserError {
    /// The server has no figures because the holding was not held then.
    fileprivate var isNotHeld: Bool {
        if case .refused(_, let code, _, _, _) = self { code == "not_held" } else { false }
    }
}
