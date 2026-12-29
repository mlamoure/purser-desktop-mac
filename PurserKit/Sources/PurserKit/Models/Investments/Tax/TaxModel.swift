import Foundation
import Observation
import PurserAPI

/// What selling did and would do to the taxes of a year: for every taxable account, for those of a
/// group, or for one. Without its views; everything it shows is observed.
@MainActor @Observable public final class TaxModel {
    public typealias Row = TaxRow<TaxColumn>

    /// The account whose page this is. Nil for Investments.
    public let account: String?
    public let choices: InvestmentChoices
    /// The year the person chose. Nil for the server's, which is this one.
    public var chosenYear: Int? { didSet { if chosenYear != oldValue { read() } } }
    public var view = UnsoldView.holding { didSet { if view != oldValue { read() } } }
    /// Whether every lot that turns long-term is listed, and not the first of them.
    public var showsEveryTurning = false
    public private(set) var isExporting = false

    private struct Asked: Equatable, Sendable {
        let scope: InvestmentScope
        var year: Int?
        var view: UnsoldView?
    }

    private let summary = SpendingPart<Asked, TaxSummary>()
    private let sales = PagedRead<Asked, TaxSales> { $0.nextCursor }
    private let unsold = PagedRead<Asked, TaxUnsold> { $0.nextCursor }
    /// Names the groups there are, and says whether there is an account at all.
    private let portfolio = SpendingPart<Bool, PortfolioRead>()
    private let info = SpendingPart<Bool, Components.Schemas.AccountOut>()
    /// Every account, the closed ones too: their sales count. The tax reads name no currency.
    private let known = SpendingPart<Bool, [Components.Schemas.AccountOut]>()
    private var lots: [String: SpendingPart<Bool, LotsRead>] = [:]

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

    /// Reads the view, once.
    public func start() {
        guard !hasStarted else { return }
        hasStarted = true
        read()
        struct Seen: Equatable, Sendable {
            let scope: InvestmentScope
            let year: Int?
            let cursors: [String?]
        }
        following = Task { [weak self] in
            for await _ in Observations({ [weak self] in
                Seen(
                    scope: self?.scope ?? .all, year: self?.summary.answer?.value.year,
                    cursors: (self?.sales.cursors ?? []) + (self?.unsold.cursors ?? []))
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
        summary.isPaused = on
        sales.isPaused = on
        unsold.isPaused = on
        portfolio.isPaused = on
        info.isPaused = on
        known.isPaused = on
        for part in lots.values { part.isPaused = on }
    }

    /// Asks again for what could not be read.
    public func tryAgain() {
        reads.refresh(
            "/investments/tax", "/investments/tax/sales", "/investments/tax/unsold",
            "/holdings/portfolio", "/accounts")
        for position in lots.keys { reads.refresh("/positions/\(position)/lots") }
    }

    /// A group with no open account is not asked for: it reads as every account.
    public var scope: InvestmentScope {
        if let account { return .account(account) }
        guard let group = choices.group else { return .all }
        return portfolio.answer != nil && !groups.contains(group) ? .all : .group(group)
    }

    private func read() {
        guard hasStarted else { return }
        let scope = scope
        if let account {
            info.read(.get("/accounts/\(account)"), about: true, from: reads)
        } else {
            portfolio.read(
                .portfolio(.all, grouping: .account, period: nil, benchmarks: nil, asOf: nil),
                about: true, from: reads)
            known.read(
                .get(
                    "/accounts", query: [("include_hidden", "true"), ("include_closed", "true")]),
                about: true, from: reads)
        }
        let year = chosenYear.map { [("year", String($0))] } ?? []
        summary.read(
            .get("/investments/tax", query: scope.query + year),
            about: Asked(scope: scope, year: chosenYear), from: reads)
        unsold.read(about: Asked(scope: scope, view: view), from: reads) { [view] cursor in
            .unsold(scope, view: view, cursor: cursor)
        }
        // The year the figures are of, so that both are of the same one.
        if let shown = summary.answer, !summary.isStale, !shown.value.accounts.isEmpty {
            let asked = Asked(scope: scope, year: shown.value.year)
            sales.read(about: asked, from: reads) { cursor in
                .get(
                    "/investments/tax/sales",
                    query: scope.query + [("year", String(shown.value.year))]
                        + (cursor.map { [("cursor", $0)] } ?? []))
            }
        }
        for position in lots.keys { readLots(of: position) }
    }

    private func readLots(of position: String) {
        let part = lots[position] ?? SpendingPart()
        part.isPaused = isPaused
        lots[position] = part
        part.read(.lots(of: position), about: true, from: reads)
    }

    /// The person opened a holding: its lots are read.
    public func open(_ position: String) {
        if lots[position] == nil { readLots(of: position) }
    }

    public func close(_ position: String) { lots[position] = nil }

    // MARK: What it shows

    private var data: TaxSummary? { summary.answer?.value }
    /// Of the figures and of what turns long-term soon. Each list is an answer of its own, which can
    /// be of other accounts while the next one is on its way, so each has the currency of its own.
    public var currency: String { currency(of: data?.accounts) }
    public var unsoldCurrency: String { currency(of: unsold.answer?.pages.first?.accounts) }
    public var soldCurrency: String { currency(of: sales.answer?.pages.first?.accounts) }

    /// The page's account's own, or the one that all the accounts of an answer share. Not known when
    /// they differ, or before the accounts are read: a sign that may be wrong is worse than none.
    private func currency(of accounts: [Components.Schemas.TaxAccountOut]?) -> String {
        if account != nil { return info.answer?.value.currency ?? Values.unknownCurrency }
        guard let known = known.answer?.value, let accounts, !accounts.isEmpty else {
            return Values.unknownCurrency
        }
        return Currencies(known).shared(by: accounts.map(\.accountId))
    }
    private var words: TaxWords { TaxWords(currency: currency, values: session.values) }
    private func rows(in currency: String) -> TaxRows {
        TaxRows(
            scope: scope, year: data?.year,
            words: TaxWords(currency: currency, values: session.values))
    }

    public var hasRead: Bool { data != nil }
    public var isStale: Bool { summary.isStale }
    public var problem: String? {
        summary.problem.map { "Could not load the tax figures: \(ErrorWords($0).sentence)" }
    }

    /// There is no brokerage account at all.
    public var isEmpty: Bool {
        account == nil
            && portfolio.answer.map { $0.value.accounts.isEmpty && $0.value.groups.isEmpty }
                == true
    }
    /// There are accounts, and none of them is taxed.
    public var hasNoTaxable: Bool { data?.accounts.isEmpty == true }
    public var groups: [String] {
        (portfolio.answer?.value.groups ?? []).compactMap { $0.value1?.rawValue ?? $0.value2 }
    }

    /// The years there is something to show for, the newest first.
    public var years: [Int] { hasNoTaxable ? [] : data?.years ?? [] }
    /// The year that is asked for, or the server's.
    public var year: Int? { chosenYear ?? data?.year }

    /// Every page of what is not sold yet and of the sales is here, and both are of the accounts, the
    /// year and the view that are chosen now. Until then the lists stop short, though their totals
    /// are of all, or one is still of the choice before.
    public var listsAreComplete: Bool {
        guard !summary.isStale, let summary = summary.answer,
            summary.subject == Asked(scope: scope, year: chosenYear)
        else { return false }
        return unsold.isComplete && unsold.answer?.subject == Asked(scope: scope, view: view)
            && sales.isComplete
            && sales.answer?.subject == Asked(scope: scope, year: summary.value.year)
    }

    public var figures: [TaxFigure] { data.map(words.tiles) ?? [] }
    public var leftOut: String? { data.flatMap { words.leftOut($0.leftOut) } }
    public static var noTax: String { TaxWords.noTax }
    public static var noAccounts: String { TaxWords.noAccounts }

    // MARK: Turning long-term soon

    /// How many are listed before the person asks for all.
    private static let few = 8

    public var turningLong: [Row] {
        let all = data.map(rows(in: currency).turningLong) ?? []
        return showsEveryTurning ? all : Array(all.prefix(Self.few))
    }

    /// `Show All 12`, while some are left out.
    public var showAllTurning: String? {
        guard !showsEveryTurning, let count = data?.turningLong.count, count > Self.few else {
            return nil
        }
        return "Show All \(count)"
    }

    // MARK: Not sold yet

    public var unsoldRows: [Row] {
        guard let answer = unsold.answer else { return [] }
        let read = lots.compactMapValues { part -> LotsOfHolding? in
            if let answer = part.answer { return .read(answer.value) }
            return part.problem.map { .failed(ErrorWords($0).sentence) }
        }
        return rows(in: unsoldCurrency)
            .unsold(answer.pages, view: answer.subject.view ?? view, lots: read)
    }

    /// The view the rows are of, while another is on its way.
    public var unsoldShown: UnsoldView { unsold.answer?.subject.view ?? view }
    public var unsoldIsStale: Bool { unsold.isStale }
    public var unsoldProblem: String? {
        unsold.problem.map {
            "Could not load what is not sold yet: \(ErrorWords($0).sentence)"
        }
    }
    public var unsoldEmpty: String? {
        guard let answer = unsold.answer, unsoldRows.isEmpty else { return nil }
        return words.empty(answer.subject.view ?? view)
    }
    /// There may be a holding that a sale can be estimated of. Only the list by holding says that
    /// there is none.
    public var canSell: Bool {
        guard hasRead, !hasNoTaxable else { return false }
        guard unsoldShown == .holding, unsold.answer != nil else { return true }
        return unsoldRows.contains { $0.canEstimate }
    }
    public var excluded: String? { unsold.answer?.pages.first.flatMap(words.excluded) }

    // MARK: Sold

    public var soldTitle: String { data.map { "Sold in \($0.year)" } ?? "Sold" }
    public var soldRows: [Row] { sales.answer.map { rows(in: soldCurrency).sold($0.pages) } ?? [] }
    public var hasWashSale: Bool { sales.answer?.pages.first.map(TaxRows.hasWashSale) ?? false }
    public var soldIsStale: Bool { sales.isStale }
    public var soldProblem: String? {
        sales.problem.map { "Could not load the sales: \(ErrorWords($0).sentence)" }
    }
    public var soldEmpty: String? {
        guard let first = sales.answer?.pages.first, soldRows.isEmpty else { return nil }
        return words.nothingSold(in: first.year)
    }

    /// Where the lots of an account came from.
    public struct LotSource: Identifiable, Hashable, Sendable {
        public let id: String
        public let name: String
        public let words: String
    }

    public var lotSources: [LotSource] {
        sales.answer?.pages.first?.feedAccounts.map {
            LotSource(id: $0.accountId, name: $0.name, words: words.source($0.lotsAsOf))
        } ?? []
    }

    // MARK: The agent

    /// The whole view.
    public var anchor: AgentAnchor? {
        data.map {
            AgentAnchor(
                label: "Tax view for \($0.year)", anchor: TaxAnchor.view(scope, year: $0.year))
        }
    }

    public func anchor(of figure: TaxFigure) -> AgentAnchor {
        AgentAnchor(
            label: "\(figure.tile.label) · \(figure.tile.value)",
            anchor: TaxAnchor.view(scope, year: data?.year, part: figure.part))
    }

    public var turningAnchor: AgentAnchor {
        AgentAnchor(
            label: "Turning long-term soon",
            anchor: TaxAnchor.view(scope, year: data?.year, part: .turningLong))
    }

    /// What is chosen on the page, as the web sends it with a question.
    public var filters: JSONValue {
        var filters: [String: JSONValue] = ["tab": "tax"]
        if case .group(let group) = scope { filters["group"] = .string(group) }
        if let chosenYear { filters["year"] = .string(String(chosenYear)) }
        return .object(filters)
    }

    // MARK: The file

    /// `purser-sales-2026.csv`
    public var exportName: String { "purser-sales-\(data?.year ?? 0).csv" }
    public var canExport: Bool { data != nil && !hasNoTaxable && !isExporting }

    /// The year's sales as the server writes them.
    public func export() async throws -> Data {
        guard let client = session.client, let year = data?.year else {
            throw PurserError.signedOut("")
        }
        isExporting = true
        defer { isExporting = false }
        let file = try await client.write(
            .get("/investments/tax/sales.csv", query: scope.query + [("year", String(year))])
        ).body
        // Signed out meanwhile: it is not for whoever is at this Mac now.
        guard reads === session.reads else { throw CancellationError() }
        return file
    }
}

extension APIRequest {
    /// What is not sold yet, a page of it.
    static func unsold(
        _ scope: InvestmentScope, view: UnsoldView, cursor: String?
    ) -> APIRequest {
        .get(
            "/investments/tax/unsold",
            query: scope.query + [("view", view.rawValue)]
                + (cursor.map { [("cursor", $0)] } ?? []))
    }

    /// The open lots of a position, as many as one answer holds.
    static func lots(of position: String) -> APIRequest {
        .get("/positions/\(position)/lots", query: [("limit", "200")])
    }
}
