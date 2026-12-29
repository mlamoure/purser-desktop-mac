import Foundation
import PurserAPI

/// Makes the lines of the tax view's tables.
struct TaxRows {
    typealias Row = TaxRow<TaxColumn>

    let scope: InvestmentScope
    let year: Int?
    let words: TaxWords

    private var values: Values { words.values }
    private var figures: HoldingCells {
        HoldingCells(currency: words.currency, benchmark: nil, values: values)
    }

    private func day(_ text: String?) -> HoldingCell {
        guard let day = LedgerDay(text ?? "") else { return .none() }
        return HoldingCell(values.day(day), exact: day.iso)
    }

    private func quantity(_ text: String?) -> HoldingCell {
        HoldingCell(values.quantity(text), exact: text)
    }

    private func quiet(_ text: String) -> HoldingCell { HoldingCell(text, tone: .secondary) }

    private func gain(_ text: String?) -> String {
        values.money(Money(text), currency: words.currency, sign: .always)
    }

    // MARK: Turning long-term

    func turningLong(_ read: TaxSummary) -> [Row] {
        read.turningLong.map { lot in
            var row = Row(
                id: lot.lotId,
                [
                    .holding: HoldingCell(lot.symbol), .account: quiet(lot.accountName),
                    .shares: quantity(lot.quantity), .gain: figures.gain(lot.gain),
                    .longFrom: HoldingCell(
                        values.day(LedgerDay(lot.longFrom)),
                        detail: words.wait(from: read.asOf, to: lot.longFrom), exact: lot.longFrom),
                ])
            identify(&row, lot)
            return row
        }
    }

    private func identify(_ row: inout Row, _ lot: TaxLot) {
        row.account = lot.accountId
        row.symbol = lot.symbol
        row.lot = lot.lotId
        row.canEstimate = true
        row.anchor = AgentAnchor(
            label: "\(lot.symbol) lot of \(values.day(LedgerDay(lot.acquiredOn))) · "
                + gain(lot.gain),
            anchor: HoldingsRows.anchor(
                account: lot.accountId, symbol: lot.symbol, lot: lot.lotId))
    }

    // MARK: Not sold yet

    /// The holdings or the lots, with the total at the foot. `lots` has what was read of the
    /// positions that are open.
    func unsold(_ pages: [TaxUnsold], view: UnsoldView, lots: [String: LotsOfHolding]) -> [Row] {
        guard let first = pages.first else { return [] }
        let rows =
            view == .holding
            ? pages.flatMap(\.holdings).map { row($0, lots: $0.positionId.flatMap { lots[$0] }) }
            : pages.flatMap(\.lots).map(row)
        guard !rows.isEmpty else { return [] }
        var total = Row(
            id: "total",
            [
                .holding: HoldingCell("Total"), .costBasis: figures.money(first.totals.costBasis),
                .value: figures.money(first.totals.value),
                .shortTerm: figures.gain(first.totals.shortTermGain),
                .longTerm: figures.gain(first.totals.longTermGain),
            ])
        total.isTotal = true
        total.anchor = AgentAnchor(
            label: "Not sold yet · \(view.words) · Total",
            anchor: TaxAnchor.view(scope, year: year, part: .unsoldTable, view: view))
        return rows + [total]
    }

    private func row(_ holding: TaxHolding, lots: LotsOfHolding?) -> Row {
        // Without lots that count, the whole holding's value and no cost.
        let hasLots = holding.lotCount > 0
        let value = hasLots ? holding.lotsValue : holding.marketValue
        var row = Row(
            id: "\(holding.accountId):\(holding.symbol)",
            [
                .holding: HoldingCell(
                    holding.symbol,
                    detail: [holding.name, words.notes(holding)].compactMap(\.self)
                        .joined(separator: " · ").nonEmpty),
                .account: quiet(holding.accountName),
                .costBasis: hasLots ? figures.money(holding.lotsCostBasis) : .none(),
                .value: figures.money(value),
                .shortTerm: figures.gain(holding.shortTermGain),
                .longTerm: figures.gain(holding.longTermGain),
                .lots: HoldingCell(words.lots(holding), tone: .secondary),
            ])
        row.account = holding.accountId
        row.symbol = holding.symbol
        row.needsLots = holding.hasNoLots
        row.canEstimate = SellWords.noEstimate(holding) == nil
        row.anchor = AgentAnchor(
            label: "\(holding.symbol) in \(holding.accountName) · "
                + "\(values.money(Money(value), currency: words.currency)) · Not sold yet",
            anchor: TaxAnchor.holding(
                account: holding.accountId, symbol: holding.symbol, year: year))
        if hasLots, let position = holding.positionId {
            row.position = position
            row.children = children(of: holding, position, lots)
        }
        return row
    }

    private func children(
        of holding: TaxHolding, _ position: String, _ lots: LotsOfHolding?
    ) -> [Row] {
        func note(_ text: String) -> Row {
            var row = Row(id: "\(position):note", [.holding: quiet(text)])
            row.isQuiet = true
            return row
        }
        guard case .read(let read) = lots else {
            if case .failed(let why) = lots { return [note("Could not load the lots: \(why)")] }
            return [note("Loading lots…")]
        }
        var rows = read.lots.map { lot in
            let isLong = lot.term.value1 == .long
            var row = Row(
                id: lot.id,
                [
                    .holding: HoldingCell(
                        values.day(LedgerDay(lot.acquiredOn)),
                        detail: "\(values.quantity(lot.remaining)) sh", exact: lot.acquiredOn),
                    .bought: day(lot.acquiredOn), .shares: quantity(lot.remaining),
                    .costBasis: figures.money(lot.remainingBasis),
                    .value: figures.money(lot.marketValue),
                    .shortTerm: isLong ? .none() : figures.gain(lot.unrealizedGain),
                    .longTerm: isLong ? figures.gain(lot.unrealizedGain) : .none(),
                    .lots: quiet(words.term(isLong: isLong, longFrom: lot.longOn)),
                ])
            row.account = holding.accountId
            row.symbol = holding.symbol
            row.lot = lot.id
            row.anchor = AgentAnchor(
                label: "\(holding.symbol) lot of \(values.day(LedgerDay(lot.acquiredOn)))",
                anchor: HoldingsRows.anchor(
                    account: holding.accountId, symbol: holding.symbol, lot: lot.id))
            return row
        }
        if let left = Money(read.summary.unallocatedQuantity), left.isPositive {
            var row = Row(
                id: "\(position):not in a lot",
                [
                    .holding: HoldingCell(
                        "Not in a lot", detail: "\(values.quantity(left.string)) sh"),
                    .shares: quantity(left.string),
                    .costBasis: HoldingCell("unknown", tone: .secondary, exact: ""),
                    .value: figures.money(read.unallocatedValue), .shortTerm: .none(),
                    .longTerm: .none(),
                ])
            row.isQuiet = true
            row.account = holding.accountId
            row.symbol = holding.symbol
            rows.append(row)
        }
        if read.nextCursor != nil {
            var row = Row(
                id: "\(position):more", [.holding: HoldingCell("Every lot of \(holding.symbol)")])
            row.account = holding.accountId
            row.symbol = holding.symbol
            rows.append(row)
        }
        return rows
    }

    private func row(_ lot: TaxLot) -> Row {
        let isLong = lot.term.value1 == .long
        var row = Row(
            id: lot.lotId,
            [
                .holding: HoldingCell(
                    lot.symbol,
                    detail: "\(values.day(LedgerDay(lot.acquiredOn))) · "
                        + "\(values.quantity(lot.quantity)) sh"),
                // Each apart too, for a file.
                .bought: day(lot.acquiredOn), .shares: quantity(lot.quantity),
                .account: quiet(lot.accountName), .costBasis: figures.money(lot.costBasis),
                .value: figures.money(lot.value),
                .shortTerm: isLong ? .none() : figures.gain(lot.gain),
                .longTerm: isLong ? figures.gain(lot.gain) : .none(),
                .lots: quiet(words.term(isLong: isLong, longFrom: lot.longFrom)),
            ])
        identify(&row, lot)
        return row
    }

    // MARK: Sold

    static func hasWashSale(_ read: TaxSales) -> Bool {
        terms(read).contains { Money($0.total.washSaleAdjustment)?.isZero == false }
    }

    /// The terms that have sales, in the web's order.
    static func terms(
        _ read: TaxSales
    ) -> [(id: String, title: String, total: Components.Schemas.TaxTermTotalOut)] {
        let totals = read.totals.additionalProperties
        return [("short", "Short-term"), ("long", "Long-term"), ("unknown", "No term")]
            .compactMap { id, title in
                totals[id].flatMap { $0.rows > 0 ? (id, title, $0) : nil }
            }
    }

    /// Every sale of the year, and under them the totals by term.
    func sold(_ pages: [TaxSales]) -> [Row] {
        guard let first = pages.first else { return [] }
        let rows = pages.flatMap(\.rows).map { row($0, year: first.year) }
        guard !rows.isEmpty else { return [] }
        return rows
            + Self.terms(first).map { id, title, total in
                var row = Row(
                    id: "total.\(id)",
                    [
                        .sold: HoldingCell(
                            title,
                            detail: total.withoutGain > 0
                                ? values.count(
                                    total.withoutGain, "lot without a gain", "lots without a gain")
                                : nil),
                        .proceeds: figures.money(total.proceeds),
                        .costBasis: figures.money(total.costBasis),
                        .gain: figures.gain(total.realizedGain),
                        .washSale: figures.money(total.washSaleAdjustment),
                    ])
                row.isTotal = true
                row.anchor = AgentAnchor(
                    label: "Sold in \(first.year) · \(title) totals",
                    anchor: TaxAnchor.view(scope, year: first.year, part: .soldTable))
                return row
            }
    }

    private func row(_ sale: TaxSale, year: Int) -> Row {
        var cost = figures.money(sale.costBasis)
        if sale.costSource?.value1 == .average { cost.detail = "average cost" }
        var row = Row(
            id: sale.id,
            [
                .sold: day(sale.disposedOn), .holding: HoldingCell(sale.symbol),
                .account: quiet(sale.accountName), .shares: quantity(sale.quantity),
                .proceeds: figures.money(sale.proceeds), .costBasis: cost,
                .gain: figures.gain(sale.realizedGain),
                .term: HoldingCell(values.choice(.lotTerm, sale.term?.value1?.rawValue)),
                .washSale: figures.money(sale.washSaleAdjustment), .bought: day(sale.acquiredOn),
            ])
        row.account = sale.accountId
        row.symbol = sale.symbol
        row.anchor = AgentAnchor(
            label: "\(values.quantity(sale.quantity)) \(sale.symbol) sold "
                + "\(values.day(LedgerDay(sale.disposedOn))) · \(gain(sale.realizedGain))",
            anchor: TaxAnchor.sale(sale, year: year))
        return row
    }
}

/// What is known of the lots of a holding that is open.
enum LotsOfHolding: Equatable {
    case read(LotsRead)
    case failed(String)
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
