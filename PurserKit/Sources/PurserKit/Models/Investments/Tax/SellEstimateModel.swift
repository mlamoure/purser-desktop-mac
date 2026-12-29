import Foundation
import Observation
import PurserAPI

/// What If I Sell: a holding, some of its shares and which ones, and what the sale would bring.
/// Purser's server estimates each of them; nothing is recorded.
@MainActor @Observable public final class SellEstimateModel {
    public struct Holding: Identifiable, Hashable, Sendable {
        /// The account and the symbol.
        public let id: String
        public let account: String
        public let symbol: String
        /// `EXTM · Taxable Brokerage`
        public let title: String
        /// Why a sale cannot be estimated.
        public let reason: String?
        let accountName: String
        let position: String?
        let quantity: String?

        init(_ holding: TaxHolding) {
            id = "\(holding.accountId):\(holding.symbol)"
            account = holding.accountId
            symbol = holding.symbol
            title = "\(holding.symbol) · \(holding.accountName)"
            reason = SellWords.noEstimate(holding)
            accountName = holding.accountName
            position = holding.positionId
            quantity = holding.quantity
        }
    }

    /// A lot that shares can be taken from.
    public struct Lot: Identifiable, Hashable, Sendable {
        public let id: String
        /// `Mar 1, 2026 · Payroll`
        public let title: String
        /// The shares left in it.
        public let left: String
    }

    // MARK: What is asked

    /// Nil until one is chosen: then it is the one the sheet was opened for, or the first there is.
    private var chosen: String?
    public var shares = "" { didSet { if shares != oldValue { ask() } } }
    private var chosenWay: SellWay?
    /// The shares typed for each lot.
    public private(set) var fromLots: [String: String] = [:]

    // MARK: What is known

    private let holdingsRead = PagedRead<Bool, TaxUnsold> { $0.nextCursor }
    private let info = SpendingPart<String, Components.Schemas.AccountOut>()
    private let lotsRead = SpendingPart<String, LotsRead>()
    /// How many shares the lots of the position hold, which the first question answers.
    private var counts: (position: String, estimate: SellEstimate)?
    private var countProblem: String?
    private var found: (asked: SaleAsked, estimate: SellEstimate)?
    private var refusal: (asked: SaleAsked, sentence: String)?

    @ObservationIgnored let session: AppSession
    @ObservationIgnored private let reads: Reads
    @ObservationIgnored private let client: PurserClient
    @ObservationIgnored private let scope: InvestmentScope
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var counting: (position: String, task: Task<Void, Never>)?

    /// `account` and `symbol` are the holding it is opened for. Nil without a server.
    public init?(
        scope: InvestmentScope, account: String? = nil, symbol: String? = nil, session: AppSession
    ) {
        guard let reads = session.reads, let client = session.client else { return nil }
        self.scope = scope
        self.session = session
        self.reads = reads
        self.client = client
        if let account, let symbol { chosen = "\(account):\(symbol)" }
    }

    isolated deinit { stop() }

    /// Reads the holdings, once.
    public func start() {
        guard following == nil else { return }
        read()
        struct Seen: Equatable, Sendable {
            let cursors: [String?]
            let holding: Holding?
            let way: SellWay
        }
        following = Task { [weak self] in
            for await _ in Observations({ [weak self] in
                Seen(
                    cursors: self?.holdingsRead.cursors ?? [], holding: self?.holding,
                    way: self?.way ?? .fifo)
            }) {
                guard let self else { return }
                read()
                count()
                // The account's own method may have come after the shares.
                ask()
            }
        }
    }

    public func stop() {
        following?.cancel()
        asking?.cancel()
        counting?.task.cancel()
    }

    private func read() {
        holdingsRead.read(about: true, from: reads) { [scope] cursor in
            .unsold(scope, view: .holding, cursor: cursor)
        }
        guard let holding else { return }
        info.read(.get("/accounts/\(holding.account)"), about: holding.account, from: reads)
        if way == .choose, let position {
            lotsRead.read(.lots(of: position), about: position, from: reads)
        }
    }

    /// First bought never refuses for a lot without a cost, and all the shares ask for every lot.
    private func count() {
        guard let position, let quantity = holding?.quantity, counts?.position != position,
            counting?.position != position
        else { return }
        counting?.task.cancel()
        countProblem = nil
        let asked = SaleAsked(quantity: quantity, way: .fifo)
        let task = Task { [weak self, client] in
            let answer = await Self.estimate(position, asked, client)
            guard let self, !Task.isCancelled, self.position == position else { return }
            switch answer {
            case .success(let estimate):
                counts = (position, estimate)
                if shares.isEmpty, let held = Money(estimate.lotShares) {
                    shares = values.editableQuantity(held)
                }
            case .failure(let error): countProblem = ErrorWords(error).sentence
            }
        }
        counting = (position, task)
    }

    private static func estimate(
        _ position: String, _ asked: SaleAsked, _ client: PurserClient
    ) async -> Result<SellEstimate, any Error> {
        do {
            return .success(
                try await client.write(
                    .json("POST", "/positions/\(position)/sell-estimate", .object(asked.body))
                ).decode(SellEstimate.self))
        } catch { return .failure(error) }
    }

    /// Asks once typing pauses. Only the answer to the last question is shown.
    private func ask() {
        guard let position, let asked, asked != found?.asked, asked != refusal?.asked else {
            asking?.cancel()
            return
        }
        asking?.cancel()
        asking = Task { [weak self, client] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let answer = await Self.estimate(position, asked, client)
            guard let self, !Task.isCancelled, self.position == position else { return }
            switch answer {
            case .success(let estimate):
                refusal = nil
                found = (asked, estimate)
            case .failure(let error): refusal = (asked, ErrorWords(error).sentence)
            }
        }
    }

    // MARK: The choices

    private var values: Values { session.values }
    private var words: SellWords {
        SellWords(currency: currency, values: values)
    }
    /// That of the holding's account. What was read last may still be another holding's.
    var currency: String {
        guard let info = info.answer, info.subject == holding?.account else {
            return Values.unknownCurrency
        }
        return info.value.currency
    }

    public var holdings: [Holding] {
        holdingsRead.answer?.pages.flatMap(\.holdings).map(Holding.init) ?? []
    }

    public var holding: Holding? {
        let all = holdings
        // One the sheet was opened for may be on a later page.
        if let chosen {
            return all.first { $0.id == chosen } ?? (holdingsRead.isComplete ? firstOf(all) : nil)
        }
        return firstOf(all)
    }

    private func firstOf(_ all: [Holding]) -> Holding? {
        all.first { $0.reason == nil } ?? all.first
    }

    public func choose(_ holding: Holding) {
        guard holding.id != self.holding?.id else { return }
        asking?.cancel()
        chosen = holding.id
        found = nil
        refusal = nil
        chosenWay = nil
        fromLots = [:]
        shares = ""
        counts = nil
        counting?.task.cancel()
        counting = nil
        read()
        count()
    }

    /// The position a sale can be estimated of.
    private var position: String? { holding.flatMap { $0.reason == nil ? $0.position : nil } }
    public var canEstimate: Bool { position != nil }

    /// The account's own method until the person chooses.
    public var way: SellWay {
        get {
            if let chosenWay { return chosenWay }
            guard let info = info.answer, info.subject == holding?.account else { return .fifo }
            return info.value.lotMethod.flatMap { SellWay(rawValue: $0.value1?.rawValue ?? "") }
                ?? .fifo
        }
        set {
            chosenWay = newValue
            read()
            ask()
        }
    }

    public var lots: [Lot] {
        guard way == .choose, let read = lotsRead.answer, read.subject == position else {
            return []
        }
        var lots = read.value.lots.map { lot in
            Lot(
                id: lot.id,
                title: [values.day(LedgerDay(lot.acquiredOn)), lot.plan].compactMap(\.self)
                    .joined(separator: " · "), left: values.quantity(lot.remaining))
        }
        if let rest = counts?.estimate.notInLot, Money(rest)?.isPositive == true {
            lots.append(
                Lot(
                    id: SaleAsked.unallocated, title: SellWords.notInLot,
                    left: values.quantity(rest)))
        }
        return lots
    }

    public var lotsProblem: String? {
        way == .choose
            ? lotsRead.problem.map { "Could not load the lots: \(ErrorWords($0).sentence)" } : nil
    }

    public func take(_ typed: String, from lot: String) {
        guard fromLots[lot] ?? "" != typed else { return }
        fromLots[lot] = typed.isEmpty ? nil : typed
        ask()
    }

    /// Whether what stands in a field is no number of shares.
    public func isWrong(_ typed: String) -> Bool {
        !typed.trimmingCharacters(in: .whitespaces).isEmpty && words.shares(typed) == nil
    }

    /// A number of shares as it was read, to stand beside its field. Nil while it is none.
    public func reading(_ typed: String) -> String? {
        words.shares(typed).flatMap { Money($0) }.map { values.asRead($0) }
    }

    /// The question as it stands. Nil while something is missing.
    private var asked: SaleAsked? {
        guard let quantity = words.shares(shares) else { return nil }
        guard way == .choose else { return SaleAsked(quantity: quantity, way: way) }
        let typed = pieces
        let pieces = typed.compactMap { lot, typed in
            words.shares(typed).map { SaleAsked.Piece(lot: lot, quantity: $0) }
        }
        guard !pieces.isEmpty, pieces.count == typed.count, !namesTooMany else { return nil }
        return SaleAsked(quantity: quantity, way: .choose, pieces: pieces)
    }

    /// The lots with shares typed for them, in the order they are listed.
    private var pieces: [(lot: String, typed: String)] {
        lots.compactMap { lot in
            fromLots[lot.id].flatMap {
                $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : (lot.id, $0)
            }
        }
    }

    private var namesTooMany: Bool { pieces.count > SaleAsked.mostPieces }

    // MARK: The answer

    public static var note: String { SellWords.note }

    /// Words in the place of everything, when there is nothing to sell.
    public var emptyWords: String? {
        holdingsRead.isComplete && holdings.isEmpty ? SellWords.noHoldings : nil
    }

    public var problems: [String] {
        let holdings = holdingsRead.problem.map {
            "Could not load the holdings: \(ErrorWords($0).sentence)"
        }
        let refused = isRefused ? refusal?.sentence : nil
        return [
            holdings, way == .choose && namesTooMany ? SellWords.tooMany : nil,
            countProblem == refused ? nil : countProblem, refused,
        ].compactMap(\.self)
    }

    private var isRefused: Bool { refusal != nil && refusal?.asked == asked }

    /// The answer on screen: of an earlier question while the next one is on its way.
    private var shown: SellEstimate? {
        guard let found, found.estimate.positionId == position, asked != nil, !isRefused else {
            return nil
        }
        return found.estimate
    }

    public var isStale: Bool { found != nil && found?.asked != asked }
    public var tiles: [ChartTile] { shown.map(words.tiles) ?? [] }
    public var notes: [String] {
        shown.map { words.notes($0, way: found?.asked.way ?? way) } ?? []
    }
    public var rows: [TaxRow<TaxColumn>] { shown.map(words.rows) ?? [] }
    /// The answer in one sentence, for VoiceOver.
    public var summary: String? { isStale ? nil : shown.map(words.summary) }

    /// The sale for the agent, once it is what the answer or the refusal is about.
    public var anchor: AgentAnchor? {
        guard let position, let holding, let asked,
            asked == found?.asked || asked == refusal?.asked
        else { return nil }
        return AgentAnchor(
            label: "What if I sell \(values.quantity(asked.quantity)) \(holding.symbol) · "
                + "\(asked.way.words) · \(holding.accountName)",
            anchor: TaxAnchor.estimate(position: position, asked))
    }
}
