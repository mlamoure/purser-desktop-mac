import Foundation
import Observation
import PurserAPI

/// How investments did over a period, without its views. Everything it shows is observed.
@MainActor @Observable public final class PerformanceModel {
    public let accounts: InvestmentAccounts
    public let choices: InvestmentChoices
    public var mode = PerformanceChartMode.value
    /// What the work is broken down by.
    public var grouping: HoldingsGrouping { didSet { if grouping != oldValue { read() } } }

    private let main = SpendingPart<InvestmentQuery, PerfRead>()
    private let rest = SpendingPart<Breakdown, PerfRead>()
    private let prices = SpendingPart<Bool, Components.Schemas.PriceStatusOut>()

    private struct Breakdown: Equatable, Sendable {
        let query: InvestmentQuery
        let grouping: HoldingsGrouping
    }

    @ObservationIgnored let session: AppSession
    @ObservationIgnored private let reads: Reads
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false

    /// Nil without a server, when there is no page to show.
    public init?(account: String? = nil, choices: InvestmentChoices, session: AppSession) {
        guard let reads = session.reads else { return nil }
        accounts = InvestmentAccounts(account: account, choices: choices, session: session)
        grouping = account == nil ? .account : .holding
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
        read()
        struct Seen: Equatable, Sendable {
            let query: InvestmentQuery?
            let groups: [String]
        }
        following = Task { [weak self] in
            for await _ in Observations({ [weak self] in
                Seen(query: self?.query, groups: self?.accounts.groups ?? [])
            }) {
                guard let self else { return }
                read()
            }
        }
    }

    public func pause() { setPaused(true) }
    public func resume() { setPaused(false) }

    private func setPaused(_ on: Bool) {
        accounts.isPaused = on
        main.isPaused = on
        rest.isPaused = on
        prices.isPaused = on
    }

    /// Asks again for what could not be read.
    public func tryAgain() { reads.refresh("/investments/performance", "/holdings/portfolio") }

    private var query: InvestmentQuery { InvestmentQuery(accounts.scope, choices) }

    private func read() {
        guard hasStarted else { return }
        accounts.read(from: reads)
        let query = query
        main.read(query.performance, about: query, from: reads)
        rest.read(
            query.breakdown(by: grouping), about: Breakdown(query: query, grouping: grouping),
            from: reads)
        prices.read(.get("/prices/status"), about: true, from: reads)
    }

    // MARK: The period

    /// The days the figures are of.
    public var firstDay: LedgerDay? { shown.flatMap { LedgerDay($0.read.period.start) } }
    public var lastDay: LedgerDay? {
        choices.asOf ?? shown.flatMap { LedgerDay($0.read.period.end) } ?? session.today
    }

    /// `Sep 27, 2026 – Dec 26, 2026`
    public var days: String? {
        shown.map { shown in
            let ends = [shown.read.period.start, shown.read.period.end]
            return ends.map { values.day(LedgerDay($0)) }.joined(separator: " – ")
        }
    }

    // MARK: What it is compared with

    /// At most two, as the server compares.
    public static let mostBenchmarks = 2

    public struct Benchmark: Hashable, Identifiable, Sendable {
        public let symbol: String
        public let title: String
        /// The colour of its line.
        public let tone: ChartTone
        /// What the target mix is made of, once it has figures.
        public let hint: String?
        public var id: String { symbol }
        /// `Stop comparing with SPY`
        public let removal: String
    }

    /// What was chosen, or what the server chose.
    private var chosen: [String] {
        choices.benchmarks ?? (shown?.read.benchmarks ?? []).map(\.symbol)
    }

    public var benchmarks: [Benchmark] {
        chosen.prefix(Self.mostBenchmarks).enumerated().map { index, symbol in
            let answer = shown?.read.benchmarks.first { $0.symbol == symbol }
            let isTarget = symbol == Values.targetMix
            return Benchmark(
                symbol: symbol, title: values.benchmark(symbol), tone: PerformanceChart.tone(index),
                hint: isTarget && answer?.endValue != nil ? answer.map(values.targetMix) : nil,
                removal: "Stop comparing with "
                    + (isTarget ? values.benchmark(symbol) : symbol))
        }
    }

    /// What can still be added. Empty with two of them.
    public var offered: [(symbol: String, title: String)] {
        guard chosen.count < Self.mostBenchmarks else { return [] }
        let known = (prices.answer?.value.benchmarks ?? []).map(\.symbol) + [Values.targetMix]
        return known.filter { !chosen.contains($0) }.map { ($0, values.benchmark($0)) }
    }

    public func compare(with symbol: String) {
        guard chosen.count < Self.mostBenchmarks, !chosen.contains(symbol) else { return }
        choices.benchmarks = chosen + [symbol]
    }

    public func stopComparing(with symbol: String) {
        choices.benchmarks = chosen.filter { $0 != symbol }
    }

    // MARK: What is on screen

    private var values: Values { session.values }

    private var shown: (query: InvestmentQuery, read: PerfRead)? {
        main.answer.map { ($0.subject, $0.value) }
    }

    public var hasRead: Bool { main.answer != nil }
    public var isStale: Bool { main.isStale }

    public var problem: String? {
        main.problem.map { "Could not load performance: \(ErrorWords($0).sentence)" }
    }

    public struct Figure: Hashable, Identifiable, Sendable {
        public let tile: ChartTile
        public let reason: String?
        public let anchor: AgentAnchor?
        public var id: String { tile.label }
    }

    /// Your gain, your return, and the first benchmark's.
    public var figures: [Figure] {
        guard let (query, read) = shown, let all = read.figures else { return [] }
        func rate(_ rate: PerfRate?, _ reason: String?) -> (text: String, reason: String?) {
            rate?.value == nil
                ? (Values.missing, values.reason(reason ?? rate?.reason)) : (values.rate(rate), nil)
        }
        func figure(
            _ label: String, _ value: String, _ tone: ChartTone, _ detail: String?,
            reason: String? = nil, asked: String? = nil
        ) -> Figure {
            Figure(
                tile: ChartTile(label: label, value: value, tone: tone, detail: detail),
                reason: reason,
                anchor: asked.map {
                    AgentAnchor(label: "\(label) · \(value)", anchor: query.figure($0))
                })
        }
        let gain = Money(all.gain)
        let own = rate(all.yourReturn, nil)
        var made = [
            figure(
                "Your gain", values.money(gain, currency: accounts.currency, sign: .always),
                gain?.tone ?? .plain, values.added(all.moneyAdded, currency: accounts.currency),
                asked: "your_gain"),
            figure(
                "Your return", own.text, Money(all.yourReturn.value)?.tone ?? .secondary,
                "on the money you had invested", reason: own.reason, asked: "your_return"),
        ]
        if let first = read.benchmarks.first {
            let its = rate(first._return, first.reason)
            made.append(
                figure(
                    values.benchmark(first.symbol), its.text,
                    first._return?.value == nil ? .secondary : .plain,
                    first.differencePoints.map(values.difference)
                        ?? (first.priceOnly ? "price only" : nil), reason: its.reason,
                    asked: "benchmark_return"))
        } else {
            made.append(
                figure(
                    "Against the market", Values.missing, .secondary,
                    "add something to compare with"))
        }
        return made
    }

    public var notices: [PerformanceNotice] {
        PerformanceNotice.of(
            shown?.read.benchmarks ?? [], scope: accounts.name,
            isAdministrator: session.person?.isAdministrator == true, values: values)
    }

    private struct ChartSource: Equatable {
        let read: PerfRead
        let mode: PerformanceChartMode
        let currency: String
        let words: WordsOf
    }
    @ObservationIgnored private let lastChart = LastMade<ChartSource, PerformanceChart>()

    public var chart: (any ChartModel)? {
        shown.map { _, read in
            let source = ChartSource(
                read: read, mode: mode, currency: accounts.currency, words: WordsOf(values))
            return lastChart.from(source) {
                PerformanceChart(
                    read, mode: mode, currency: accounts.currency, values: values)
            }
        }
    }

    private func tables(_ query: InvestmentQuery) -> PerformanceTables {
        PerformanceTables(query: query, currency: accounts.currency, values: values)
    }

    public var steps: [AnalysisRow<StepColumn>] {
        shown.map { tables($0.query).steps($0.read) } ?? []
    }

    // MARK: Who did the work

    /// On an account's own page there is one account, of one tax type.
    public var groupings: [HoldingsGrouping] {
        accounts.account == nil ? HoldingsGrouping.allCases : [.holding, .assetClass]
    }

    public var breakdown: [AnalysisRow<BreakdownColumn>] {
        guard let shown, let answer = rest.answer else { return [] }
        return tables(answer.subject.query).breakdown(
            answer.value.rows ?? [], of: shown.read, by: answer.subject.grouping)
    }

    public var breakdownIsStale: Bool { rest.isStale || main.isStale }

    public var breakdownProblem: String? {
        rest.problem.map { "Could not load the breakdown: \(ErrorWords($0).sentence)" }
    }

    /// `vs SPY`
    public var versusTitle: String {
        guard let first = shown?.read.benchmarks.first else {
            return BreakdownColumn.versus.title
        }
        return "vs "
            + (first.symbol == Values.targetMix ? values.benchmark(first.symbol) : first.symbol)
    }

    public var breakdownNote: String? {
        shown?.read.benchmarks.first?.symbol == Values.targetMix
            ? "The target mix compares the whole scope, not each row." : nil
    }

    // MARK: For the agent

    public var chartAnchor: AgentAnchor? {
        shown.map { query, read in
            var more: [String: JSONValue] = [
                "mode": .string(mode.rawValue),
                "series": .array(
                    (["your investments"] + read.benchmarks.map(\.symbol)
                        + (mode == .value ? ["starting value plus money added"] : []))
                        .map(JSONValue.string)),
            ]
            if let chosen = query.benchmarks {
                more["benchmark"] = .array(
                    chosen.prefix(Self.mostBenchmarks).map(JSONValue.string))
            }
            return AgentAnchor(
                label: "Chart · Performance · \(mode.title)",
                anchor: query.chart(
                    "investment_performance", from: read.period.start, to: read.period.end,
                    more: more))
        }
    }

    public var filters: JSONValue { query.filters(tab: "performance") }
}
