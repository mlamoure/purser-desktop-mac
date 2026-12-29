import Foundation
import Observation
import PurserAPI

/// What investments are made of, without its views: the mix, the target, what is unclassified,
/// where each class sits, and the mix over time. Everything it shows is observed.
@MainActor @Observable public final class AllocationModel {
    public let accounts: InvestmentAccounts
    public let choices: InvestmentChoices
    public var location = LocationGrouping.taxType

    private let main = SpendingPart<InvestmentQuery, AllocationRead>()
    private let past = SpendingPart<InvestmentQuery, MixHistoryRead>()

    @ObservationIgnored let session: AppSession
    @ObservationIgnored private let reads: Reads
    @ObservationIgnored private let client: PurserClient
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false

    /// Nil without a server, when there is no page to show.
    public init?(account: String? = nil, choices: InvestmentChoices, session: AppSession) {
        guard let reads = session.reads, let client = session.client else { return nil }
        accounts = InvestmentAccounts(account: account, choices: choices, session: session)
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
        past.isPaused = on
    }

    /// Asks again for what could not be read.
    public func tryAgain() {
        reads.refresh(
            "/investments/allocation", "/investments/allocation/history", "/holdings/portfolio")
    }

    private var query: InvestmentQuery { InvestmentQuery(accounts.scope, choices) }

    private func read() {
        guard hasStarted else { return }
        accounts.read(from: reads)
        let query = query
        main.read(query.allocation, about: query, from: reads)
        past.read(query.mixHistory, about: query, from: reads)
    }

    // MARK: What is on screen

    private var values: Values { session.values }
    private var currency: String { accounts.currency }

    public var hasRead: Bool { main.answer != nil }
    public var isStale: Bool { main.isStale }
    public var problem: String? {
        main.problem.map { "Could not load the asset mix: \(ErrorWords($0).sentence)" }
    }

    /// The day the mix is of.
    public var day: LedgerDay? {
        choices.asOf ?? main.answer.flatMap { LedgerDay($0.value.asOf) } ?? session.today
    }

    /// Nothing was held on the day.
    public var isEmpty: Bool { main.answer?.value.classes.isEmpty == true }

    private var tables: MixTables {
        MixTables(query: main.answer?.subject ?? query, currency: currency, values: values)
    }

    public var rows: [AnalysisRow<MixColumn>] {
        main.answer.map { tables.mix($0.value) } ?? []
    }

    public var bar: [MixSlice] { main.answer.map { tables.bar($0.value) } ?? [] }

    // MARK: The target

    private var target: [AssetClass: String]? {
        main.answer?.value.target?.mix?.additionalProperties.reduce(into: [:]) { mix, part in
            if let one = AssetClass(rawValue: part.key) { mix[one] = part.value }
        }
    }

    public var hasTarget: Bool { main.answer?.value.target != nil }
    public var targetBar: [MixSlice] { target.map(tables.targetBar) ?? [] }

    /// `Target · set by you`
    public var targetWords: String? {
        guard hasTarget else { return nil }
        let origin = main.answer?.value.target?.origin?.value1?.rawValue ?? "manual"
        return "Target · \(values.choice(.mixOrigin, origin))"
    }

    public var targetNote: String? {
        guard hasTarget,
            main.answer?.value.classes.contains(where: {
                $0.key == AssetClass.unclassified.rawValue
            }) == true
        else { return nil }
        return "Unclassified has no target"
    }

    private var canWrite: Bool { session.person?.canWrite == true && main.answer != nil }

    /// A target is of today, and a closed account's stays as it is.
    public var canSetTarget: Bool {
        canWrite && !isEmpty && !main.isStale && accounts.isKnown && !accounts.isClosed
            && (choices.asOf == nil || choices.asOf == session.today)
    }

    public func targetForm() -> MixForm? {
        guard canSetTarget else { return nil }
        return MixForm(
            .target(accounts.scope, title: accounts.title), stored: target, values: values,
            client: client, reads: reads)
    }

    // MARK: Classifying

    public var canClassify: Bool { canWrite }

    public func form(for holding: ClassifiedHolding) -> MixForm? {
        guard canClassify, let read = main.answer?.value else { return nil }
        return MixForm(
            .holding(holding), stored: MixTables.stored(holding.symbol, in: read), values: values,
            client: client, reads: reads)
    }

    public struct Unclassified: Hashable, Sendable {
        /// `$10,086.42 (12.0%) is unclassified`
        public let title: String
        /// The largest of them.
        public let holdings: [ClassifiedHolding]
        /// How many there are beside those.
        public let more: Int
    }

    private static let mostButtons = 6

    public var unclassified: Unclassified? {
        guard let found = main.answer?.value.unclassified, !found.symbols.isEmpty else {
            return nil
        }
        let value = values.money(Money(found.value), currency: currency)
        return Unclassified(
            title: "\(value) (\(values.shareText(found.share))) is unclassified",
            holdings: found.symbols.prefix(Self.mostButtons).map {
                ClassifiedHolding(symbol: $0.symbol, name: $0.name)
            }, more: max(0, found.symbols.count - Self.mostButtons))
    }

    /// What the page asks the agent for.
    public static let classifyRequest = "Classify these from each fund's fact sheet."

    /// Each unclassified fund, or all of them as one where a question cannot name so many.
    public var unclassifiedAnchors: [AgentAnchor] {
        guard let answer = main.answer else { return [] }
        let symbols = answer.value.unclassified.symbols
        if symbols.count > AgentLimits.items {
            return [
                AgentAnchor(
                    label: "Unclassified holdings",
                    anchor: answer.subject.allocation("unclassified"))
            ]
        }
        return symbols.map { MixTables.anchor(unclassified: $0.symbol, answer.subject) }
    }

    // MARK: Where each class sits

    /// One account is in one place.
    public var showsLocation: Bool { accounts.account == nil }

    public func locationRows(_ grouping: LocationGrouping) -> [AnalysisRow<LocationColumn>] {
        main.answer.map { tables.location($0.value, by: grouping) } ?? []
    }

    public func locationColumns(_ grouping: LocationGrouping) -> [LocationColumn] {
        main.answer.map { MixTables.columns($0.value, by: grouping) } ?? []
    }

    // MARK: Mix over time

    private struct ChartSource: Equatable {
        let read: MixHistoryRead
        let currency: String
        let words: WordsOf
    }
    @ObservationIgnored private let lastChart = LastMade<ChartSource, MixChart>()

    public var chart: (any ChartModel)? {
        past.answer.map { answer in
            let source = ChartSource(
                read: answer.value, currency: currency, words: WordsOf(values))
            return lastChart.from(source) {
                MixChart(answer.value, currency: currency, values: values)
            }
        }
    }

    /// The days the chart is of.
    public var firstDay: LedgerDay? { past.answer.flatMap { LedgerDay($0.value.period.start) } }
    public var lastDay: LedgerDay? {
        choices.asOf ?? past.answer.flatMap { LedgerDay($0.value.period.end) } ?? session.today
    }

    public var chartIsStale: Bool { past.isStale }
    public var chartProblem: String? {
        past.problem.map { "Could not load the mix over time: \(ErrorWords($0).sentence)" }
    }

    // MARK: For the agent

    public var chartAnchor: AgentAnchor? {
        past.answer.map { query, read in
            AgentAnchor(
                label: "Chart · Mix over time",
                anchor: query.chart("asset_mix", from: read.period.start, to: read.period.end))
        }
    }

    public var mixAnchor: AgentAnchor {
        AgentAnchor(label: "Asset mix", anchor: query.allocation("mix"))
    }

    public var locationAnchor: AgentAnchor {
        AgentAnchor(
            label: "Where each class sits · \(location.title)",
            anchor: query.allocation("location", ["location_by": .string(location.rawValue)]))
    }

    public var filters: JSONValue { query.filters(tab: "allocation") }
}
