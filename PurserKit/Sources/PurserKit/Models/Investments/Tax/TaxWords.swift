import Foundation
import PurserAPI

typealias TaxSummary = Components.Schemas.TaxSummaryOut
typealias TaxSales = Components.Schemas.TaxSalesOut
typealias TaxSale = Components.Schemas.TaxSaleOut
typealias TaxUnsold = Components.Schemas.TaxUnsoldOut
typealias TaxHolding = Components.Schemas.TaxHoldingOut
typealias TaxLot = Components.Schemas.TaxLotOut

/// What the tax view says around its tables. Every figure is the server's.
struct TaxWords {
    let currency: String
    let values: Values

    static let noTax = "Purser estimates no tax. File from your broker's 1099-B."
    static let noAccounts = "No taxable accounts"

    private func money(_ text: String?) -> String { values.money(Money(text), currency: currency) }

    private func gain(_ text: String?) -> String {
        values.money(Money(text), currency: currency, sign: .always)
    }

    private static func line(_ parts: [String?]) -> String {
        parts.compactMap(\.self).joined(separator: " · ")
    }

    private func some(_ count: Int, _ one: String, _ many: String) -> String? {
        count > 0 ? values.count(count, one, many) : nil
    }

    // MARK: Figures

    /// The four figures above the tables, each with its part of the view for the agent.
    func tiles(_ data: TaxSummary) -> [TaxFigure] {
        let (sold, income) = (data.sold, data.income)
        func figure(
            _ part: TaxPart, _ label: String, _ value: String, _ tone: ChartTone, _ line: String
        )
            -> TaxFigure
        {
            TaxFigure(
                part: part, tile: ChartTile(label: label, value: value, tone: tone, detail: line))
        }
        func tone(_ text: String) -> ChartTone { Money(text)?.tone ?? .plain }
        return [
            figure(
                .sold, "Sold in \(data.year)", gain(sold.gain), tone(sold.gain),
                Self.line([
                    "short-term \(gain(sold.shortTermGain))",
                    "long-term \(gain(sold.longTermGain))",
                    some(sold.withoutTerm, "lot with no term", "lots with no term"),
                    some(sold.withoutGain, "lot without a gain", "lots without a gain"),
                ])),
            figure(
                .unsold, "Not sold yet", gain(data.notSold.gain), tone(data.notSold.gain),
                Self.line([
                    "short-term \(gain(data.notSold.shortTermGain))",
                    "long-term \(gain(data.notSold.longTermGain))",
                ])),
            figure(
                .income, "Dividends and interest in \(data.year)", money(income.total), .plain,
                Self.line([
                    "dividends \(money(income.dividends))", "interest \(money(income.interest))",
                    some(income.uncategorizedRows, "uncategorized row", "uncategorized rows")
                        .map { "\($0) not counted" },
                ])),
            figure(
                .losses, "Losses you could use", money(data.losses.gain), tone(data.losses.gain),
                some(data.losses.lots, "lot is", "lots are").map { "\($0) worth less than cost" }
                    ?? "no lot is worth less than cost"),
        ]
    }

    // MARK: What is left out

    /// `Left out: Roth IRA (tax-free)`: the accounts that are not taxed.
    func leftOut(_ accounts: [Components.Schemas.TaxAccountOut]) -> String? {
        guard !accounts.isEmpty else { return nil }
        return "Left out: "
            + accounts.map {
                "\($0.name) (\(values.choice(.taxTreatment, $0.taxTreatment.value1?.rawValue ?? $0.taxTreatment.value2).lowercased()))"
            }.joined(separator: " · ")
    }

    /// `Not in the totals: 20 EXTM shares not in a lot (Taxable Brokerage) · 1 lot with no cost`
    func excluded(_ read: TaxUnsold) -> String? {
        func name(_ id: String) -> String {
            read.accounts.first { $0.accountId == id }?.name ?? ""
        }
        let left = read.excluded
        let parts =
            left.notInLot.map {
                "\(values.quantity($0.quantity)) \($0.symbol) shares not in a lot "
                    + "(\(name($0.accountId)))"
            }
            + left.overCount.map {
                "\($0.symbol): lots hold more than \(name($0.accountId)) reports"
            }
            + [
                some(left.noCostLots, "lot", "lots").map { "\($0) with no cost" },
                some(left.noPriceLots, "lot", "lots").map { "\($0) with no price" },
            ].compactMap(\.self)
        return parts.isEmpty ? nil : "Not in the totals: " + parts.joined(separator: " · ")
    }

    func empty(_ view: UnsoldView) -> String {
        view == .losses
            ? "No lot is worth less than it cost." : "Nothing is held in a taxable account."
    }

    func nothingSold(in year: Int) -> String {
        "Nothing was sold in a taxable account in \(year)."
    }

    /// Where an account's lots came from.
    func source(_ asOf: String?) -> String {
        LedgerDay(asOf ?? "").map { "lots imported from the broker as of \(values.day($0))" }
            ?? "no lots imported from the broker"
    }

    // MARK: Lots

    func term(isLong: Bool, longFrom: String?) -> String {
        if isLong { return "Long" }
        return LedgerDay(longFrom ?? "").map { "long-term from \(values.day($0))" } ?? "Short"
    }

    /// `in 82 days`
    func wait(from today: String, to day: String) -> String? {
        guard let today = LedgerDay(today), let day = LedgerDay(day) else { return nil }
        return "in " + values.count(day.ordinal - today.ordinal, "day", "days")
    }

    /// `7 lots`, `No lots`, `not counted`: whether a holding's figures are in the totals.
    func lots(_ holding: TaxHolding) -> String {
        if holding.hasNoLots { return "No lots" }
        return holding.isOverCounted
            ? "not counted" : values.count(holding.lotCount, "lot", "lots")
    }

    /// What a holding's figures leave out.
    func notes(_ holding: TaxHolding) -> String? {
        let outside = Money(holding.notInLot).map { $0.isPositive } ?? false
        let parts = [
            outside && holding.lotCount > 0
                ? "\(values.quantity(holding.notInLot)) shares not in a lot" : nil,
            some(holding.lotsWithoutGain, "lot", "lots").map {
                "\($0) without a gain; value and cost count the lots with a gain"
            },
        ].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// One of the figures above the tables.
public struct TaxFigure: Hashable, Sendable, Identifiable {
    let part: TaxPart
    public let tile: ChartTile
    public var id: String { part.rawValue }
}

extension TaxHolding {
    var isOverCounted: Bool { Money(overCount)?.isPositive ?? false }
    var hasNoLots: Bool { lotCount == 0 && !isOverCounted }
}

extension Money {
    var isPositive: Bool { !isZero && !isNegative }
}
