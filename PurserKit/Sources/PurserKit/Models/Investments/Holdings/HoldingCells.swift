import PurserAPI

typealias PortfolioRead = Components.Schemas.PortfolioOut
typealias PortfolioAccount = Components.Schemas.PortfolioAccountOut
typealias PortfolioLine = Components.Schemas.PortfolioLineOut
typealias PortfolioHolding = Components.Schemas.PortfolioHoldingOut
typealias LotsRead = Components.Schemas.LotPageOut
typealias LotRead = Components.Schemas.LotReadOut

/// Writes the figures of each kind of row, column by column. A column a row has no figure for
/// shows a dash, or nothing where the figure would make no sense.
struct HoldingCells {
    let currency: String
    let benchmark: Components.Schemas.PortfolioBenchmarkOut?
    let values: Values

    typealias Cells = [HoldingColumn: HoldingCell]

    // MARK: One figure

    func money(_ text: String?, tone: ChartTone = .plain) -> HoldingCell {
        guard let money = Money(text) else { return .none() }
        return HoldingCell(
            values.money(money, currency: currency), tone: tone, exact: money.string)
    }

    /// What one share or one coin costs.
    func price(_ text: String?, isCrypto: Bool) -> HoldingCell {
        guard isCrypto, let price = Money(text) else { return money(text) }
        return HoldingCell(values.coinPrice(price, currency: currency), exact: price.string)
    }

    func gain(_ text: String?, percent: String? = nil) -> HoldingCell {
        guard let gain = Money(text) else { return .none() }
        return HoldingCell(
            values.money(gain, currency: currency, sign: .always),
            detail: percent.map { values.plainPercent($0, sign: true) },
            tone: gain.tone, exact: gain.string)
    }

    private func percent(_ text: String?, isGain: Bool) -> HoldingCell {
        guard let percent = Money(text) else { return .none() }
        return HoldingCell(
            values.plainPercent(text, sign: isGain),
            tone: isGain ? percent.tone : .secondary,
            exact: percent.string)
    }

    private func quantity(_ text: String?) -> HoldingCell {
        text == nil ? .none() : HoldingCell(values.quantity(text), exact: text)
    }

    // MARK: Rows

    /// What an account's line and a holding of several accounts have in common.
    struct Figures {
        var quantity, price, value, costBasis, gain, gainPercent, weight: String?
        var shortTerm, longTerm: String?
        var isCrypto = false
        var priceDate: String?
        var lots: Int?
        var performance: Components.Schemas.PortfolioPerformanceOut?
    }

    func cells(_ row: Figures) -> Cells {
        var cells: Cells = [
            .shares: quantity(row.quantity),
            .price: price(row.price, isCrypto: row.isCrypto),
            .priceDate: LedgerDay(row.priceDate ?? "").map {
                HoldingCell(values.day($0), exact: $0.iso)
            } ?? .none(),
            .value: money(row.value),
            .costBasis: money(row.costBasis),
            .totalGain: gain(row.gain, percent: row.gainPercent),
            .gainPercent: percent(row.gainPercent, isGain: true),
            .weight: percent(row.weight, isGain: false),
            .shortTerm: gain(row.shortTerm),
            .longTerm: gain(row.longTerm),
            .lots: row.lots.flatMap { $0 > 0 ? HoldingCell(String($0), exact: String($0)) : nil }
                ?? .none(),
        ]
        cells.merge(period(row.performance)) { $1 }
        return cells
    }

    func cells(_ account: PortfolioAccount) -> Cells {
        var cells = period(account.performance)
        cells[.value] = money(account.total)
        cells[.costBasis] = money(account.costBasis)
        cells[.totalGain] = gain(account.unrealizedGain, percent: account.gainPct)
        cells[.gainPercent] = percent(account.gainPct, isGain: true)
        return cells
    }

    /// A lot's return runs from its purchase and not over the period.
    func cells(_ lot: LotRead, isCrypto: Bool) -> Cells {
        let isLong = lot.term.value1 == .long
        let cost = price(lot.currentBasisPerShare, isCrypto: isCrypto)
        return [
            .shares: quantity(lot.remaining),
            .price: Money(lot.currentBasisPerShare).map {
                HoldingCell(cost.text + " cost", tone: .secondary, exact: $0.string)
            } ?? .none(),
            .value: money(lot.marketValue),
            .costBasis: money(lot.remainingBasis),
            .totalGain: gain(lot.unrealizedGain, percent: lot.gainPct),
            .gainPercent: percent(lot.gainPct, isGain: true),
            .weight: HoldingCell(
                values.choice(.lotTerm, lot.term.value1?.rawValue), tone: .secondary, exact: ""),
            .shortTerm: isLong ? .none() : gain(lot.unrealizedGain),
            .longTerm: isLong ? gain(lot.unrealizedGain) : .none(),
            .yourReturn: rate(lot.totalReturn, reason: nil, detail: "since bought"),
        ]
    }

    /// Shares of no lot: what they cost is unknown, and their gain is never guessed.
    func cells(notInLot quantity: String, value: String?) -> Cells {
        [
            .shares: self.quantity(quantity), .value: money(value),
            .costBasis: HoldingCell("unknown", tone: .secondary, exact: ""),
            .totalGain: HoldingCell("basis unknown", tone: .secondary, exact: ""),
        ]
    }

    func cells(cash: String?, weight: String?) -> Cells {
        [
            .value: money(cash),
            .weight: weight == nil ? HoldingCell("") : percent(weight, isGain: false),
        ]
    }

    // MARK: Of the period

    private func period(_ read: Components.Schemas.PortfolioPerformanceOut?) -> Cells {
        guard let read else { return [:] }
        func quiet(_ text: String?, _ sign: Values.SignStyle) -> HoldingCell {
            guard let amount = Money(text), !amount.isZero else { return .none() }
            return HoldingCell(
                values.money(amount, currency: currency, sign: sign), tone: .secondary,
                exact: amount.string)
        }
        return [
            .added: quiet(read.added, .always),
            .periodGain: read.gain == nil ? .none(values.reason(read.reason)) : gain(read.gain),
            .paidOut: quiet(read.paidOut, .automatic),
            .yourReturn: rate(read._return, reason: read.reason),
            .versusBenchmark: versus(read),
        ]
    }

    private func rate(_ rate: PerfRate?, reason: String?, detail: String? = nil) -> HoldingCell {
        guard let value = Money(rate?.value) else {
            return .none(values.reason(rate?.reason ?? reason))
        }
        return HoldingCell(
            values.rate(rate, short: true), detail: detail,
            tone: value.tone, exact: value.string, basis: values.basis(rate))
    }

    private func versus(_ read: Components.Schemas.PortfolioPerformanceOut) -> HoldingCell {
        guard let benchmark else { return .none() }
        guard let points = Money(read.vsBenchmarkPoints) else {
            return .none(values.reason(benchmark.reason ?? read.reason))
        }
        return HoldingCell(
            values.points(read.vsBenchmarkPoints),
            tone: points.tone, exact: points.string)
    }
}

extension HoldingCells.Figures {
    init(_ line: PortfolioLine) {
        self.init(
            quantity: line.quantity, price: line.price, value: line.marketValue,
            costBasis: line.costBasis, gain: line.unrealizedGain, gainPercent: line.gainPct,
            weight: line.weightPct, shortTerm: line.shortTermGain, longTerm: line.longTermGain,
            isCrypto: line.kind?.value1 == .crypto, priceDate: line.priceAsOf,
            lots: line.openLots, performance: line.performance)
    }

    /// One security of several accounts has no single price day or number of lots.
    init(_ holding: PortfolioHolding) {
        self.init(
            quantity: holding.quantity, price: holding.price, value: holding.marketValue,
            costBasis: holding.costBasis, gain: holding.unrealizedGain,
            gainPercent: holding.gainPct, weight: holding.weightPct,
            shortTerm: holding.shortTermGain, longTerm: holding.longTermGain,
            isCrypto: holding.kind == "crypto", performance: holding.performance)
    }
}
