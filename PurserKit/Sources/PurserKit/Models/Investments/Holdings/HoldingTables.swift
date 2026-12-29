import PurserAPI

/// A line of one of a holding's tables.
public struct FiguresRow<Column: Hashable & Sendable>: Identifiable, Hashable, Sendable {
    public let id: String
    public var cells: [Column: HoldingCell]
    public var isTotal = false
    /// It counts for nothing: the shares of no lot, or a closed lot that was voided.
    public var isQuiet = false
    /// The lot it opens.
    public var lot: String?
    /// The closed lot Void takes away.
    public var canVoid = false
    public var anchor: AgentAnchor?

    init(id: String, _ cells: [Column: HoldingCell]) {
        self.id = id
        self.cells = cells
    }
}

public enum LotColumn: String, CaseIterable, Sendable {
    case acquired, shares, costPerShare, costBasis, value, gain, totalReturn, benchmark, term

    public var title: String {
        switch self {
        case .acquired: "Acquired"
        case .shares: "Shares"
        case .costPerShare: "Cost / share"
        case .costBasis: "Cost basis"
        case .value: "Value"
        case .gain: "Unrealized gain"
        case .totalReturn: "Total return"
        case .benchmark: "Benchmark"
        case .term: "Term"
        }
    }
}

public enum ClosedLotColumn: String, CaseIterable, Sendable {
    case acquired, sold, shares, costBasis, proceeds, gain, term, washSale, state

    public var title: String {
        switch self {
        case .acquired: "Acquired"
        case .sold: "Sold"
        case .shares: "Shares"
        case .costBasis: "Cost basis"
        case .proceeds: "Proceeds"
        case .gain: "Realized gain"
        case .term: "Term"
        case .washSale: "Wash sale"
        case .state: "Status"
        }
    }
}

typealias Disposition = Components.Schemas.DispositionOut

/// Makes the rows of a holding's lots and of those that were sold.
struct LotTables {
    let account: String
    let symbol: String
    let currency: String
    /// What the lots were asked to be compared with. Nil for the server's own choice.
    let benchmark: String?
    let values: Values

    private var figures: HoldingCells {
        HoldingCells(currency: currency, benchmark: nil, values: values)
    }

    private func quantity(_ text: String?, _ detail: String? = nil) -> HoldingCell {
        HoldingCell(values.quantity(text), detail: detail, exact: text)
    }

    private func day(_ text: String?, _ detail: String? = nil) -> HoldingCell {
        guard let day = LedgerDay(text ?? "") else { return .none() }
        return HoldingCell(values.day(day), detail: detail, exact: day.iso)
    }

    private func rate(_ rate: PerfRate?, tone: ChartTone? = nil) -> HoldingCell {
        guard let value = Money(rate?.value) else { return .none(values.reason(rate?.reason)) }
        return HoldingCell(
            values.rate(rate, short: true), tone: tone ?? value.tone, exact: value.string,
            basis: values.basis(rate))
    }

    /// The lots, oldest first, the shares in none of them, and their total.
    func lots(_ pages: [LotsRead]) -> [FiguresRow<LotColumn>] {
        guard let page = pages.first else { return [] }
        var rows = pages.flatMap(\.lots).map {
            row($0, isCrypto: page.position.kind?.value1 == .crypto)
        }
        if let left = Money(page.summary.unallocatedQuantity), !left.isZero, !left.isNegative {
            var row = FiguresRow<LotColumn>(
                id: "not in a lot",
                [
                    .acquired: HoldingCell("Not in a lot", exact: ""),
                    .shares: quantity(left.string), .value: figures.money(page.unallocatedValue),
                    .costPerShare: .none(), .costBasis: .none(), .gain: .none(),
                    .totalReturn: .none(), .benchmark: .none(),
                ])
            row.isQuiet = true
            row.anchor = AgentAnchor(
                label: "\(symbol) not in a lot",
                anchor: HoldingsRows.anchor(account: account, symbol: symbol, lot: nil))
            rows.append(row)
        }
        // The rows above come to the holding's own figures; with more shares in lots than the
        // broker counts, to the lots'.
        let over = Money(page.summary.overCount).map { !$0.isZero && !$0.isNegative } ?? false
        let (all, held) = (page.lotsTotal, page.position)
        var total = FiguresRow<LotColumn>(
            id: "total",
            [
                .acquired: HoldingCell("Total"),
                .shares: quantity(over ? all.quantity : held.quantity),
                .costBasis: figures.money(over ? all.costBasis : held.costBasis),
                .value: figures.money(over ? all.marketValue : held.marketValue),
                .gain: figures.gain(over ? all.unrealizedGain : held.unrealizedGain),
            ])
        total.isTotal = true
        return rows + [total]
    }

    private func row(_ lot: LotRead, isCrypto: Bool) -> FiguresRow<LotColumn> {
        let acquired = values.day(LedgerDay(lot.acquiredOn))
        let isLessNow = lot.openedQuantity.map { Money($0) != Money(lot.remaining) } ?? false
        var row = FiguresRow<LotColumn>(
            id: lot.id,
            [
                .acquired: day(
                    lot.acquiredOn,
                    Self.source(plan: lot.plan, acquisition: lot.acquisition, values)),
                .shares: quantity(
                    lot.remaining,
                    isLessNow ? "of \(values.quantity(lot.openedQuantity)) acquired" : nil),
                .costPerShare: figures.price(lot.currentBasisPerShare, isCrypto: isCrypto),
                .costBasis: figures.money(lot.remainingBasis),
                .value: figures.money(lot.marketValue),
                .gain: figures.gain(lot.unrealizedGain),
                .totalReturn: rate(lot.totalReturn),
                .benchmark: rate(lot.benchmarkReturn, tone: .secondary),
                .term: HoldingCell(
                    values.choice(.lotTerm, lot.term.value1?.rawValue),
                    detail: LedgerDay(lot.longOn ?? "").map { "long \(values.day($0))" }),
            ])
        row.lot = lot.id
        row.anchor = AgentAnchor(
            label: "Lot · \(symbol) · \(acquired)",
            anchor: HoldingsRows.anchor(
                account: account, symbol: symbol, lot: lot.id, benchmark: benchmark))
        return row
    }

    /// `Buy · Payroll plan`: how the shares came, when that is known, and what the lot is called.
    static func source(plan: String?, acquisition: String, _ values: Values) -> String? {
        let words = [
            acquisition == "unknown" ? nil : values.choice(.acquisition, acquisition), plan,
        ].compactMap(\.self)
        return words.isEmpty ? nil : words.joined(separator: " · ")
    }

    /// What the broker's lot list says was sold before Purser held it as lots.
    func closed(_ rows: [Disposition], canVoid: Bool) -> [FiguresRow<ClosedLotColumn>] {
        rows.map { lot in
            let isVoided = lot.voided == true
            var row = FiguresRow<ClosedLotColumn>(
                id: lot.id,
                [
                    .acquired: day(lot.acquiredOn ?? lot.disposedOn), .sold: day(lot.disposedOn),
                    .shares: quantity(lot.quantity), .costBasis: figures.money(lot.costBasis),
                    .proceeds: lot.proceeds == nil
                        ? HoldingCell("no sale", tone: .secondary, exact: "")
                        : figures.money(lot.proceeds),
                    .gain: figures.gain(lot.realizedGain),
                    .term: lot.term?.value1.map {
                        HoldingCell(values.choice(.lotTerm, $0.rawValue))
                    } ?? .none(),
                    .washSale: figures.money(lot.washSaleAdjustment),
                    .state: HoldingCell(isVoided ? "Voided" : ""),
                ])
            row.isQuiet = isVoided
            row.canVoid = canVoid && !isVoided
            return row
        }
    }
}
