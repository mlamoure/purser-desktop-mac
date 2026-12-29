import Foundation
import PurserAPI

public enum VestColumn: String, CaseIterable, Sendable {
    case day, units, status, withheld, delivered, price, lot

    public var title: String {
        switch self {
        case .day: "Vest date"
        case .units: "Units"
        case .status: "Status"
        case .withheld: "Withheld for tax"
        case .delivered: "Delivered"
        case .price: "Price at vest"
        case .lot: "Lot"
        }
    }
}

/// The awards of one symbol, and when their units come.
public struct Vesting: Sendable {
    public struct Award: Identifiable, Hashable, Sendable {
        public let id: String
        /// As it is edited: nil without a name.
        public let plan: String?
        public let title: String
        public let namedBy: String?
        /// `Granted Mar 1, 2024 · 400 units · schedule through Mar 1, 2028`
        public let detail: String
        /// `150 vested · 250 to come`. Nil when all of it has vested.
        public let progress: String?
        public let isFullyVested: Bool
        public let rows: [FiguresRow<VestColumn>]
    }

    /// `2 awards · broker's award list captured … · unvested units are not in net worth`
    public let subtitle: String
    public let tiles: [ChartTile]
    /// What has vested in full comes last.
    public let awards: [Award]

    typealias Read = Components.Schemas.AwardsOut
    private typealias Vest = Components.Schemas.VestOut

    /// Nil when there is nothing to vest.
    init?(
        _ read: Read, symbol: String, currency: String, today: LedgerDay?, values: Values
    ) {
        guard !read.awards.isEmpty, let total = read.unvested.first(where: { $0.symbol == symbol })
        else { return nil }
        func money(_ text: String?) -> String { values.money(Money(text), currency: currency) }
        func units(_ amount: Money) -> String { values.quantity(amount.string) }

        subtitle = [
            values.count(read.awards.count, "award", "awards"),
            read.capture.flatMap { LedgerDay($0.asOf) }.map {
                "broker's award list captured \(values.day($0))"
            }, "unvested units are not in net worth",
        ].compactMap(\.self).joined(separator: " · ")

        let vests = read.awards.flatMap { $0.vests ?? [] }.filter { $0.status.value1 == .vested }
        let vested = Self.sum(read.awards.map(\.vestedQuantity))
        let known = Self.sum(vests.map(Self.units))
        let unvested = HoldingsRows.units(total, values)
        let hasValue = total.value != nil && unvested != Values.missing
        let next = total.nextVestUnits.map {
            "\(values.quantity($0)) units"
                + (total.nextVestValue == nil ? "" : " ≈ \(money(total.nextVestValue))")
        }
        let shares =
            units(Self.sum(vests.map(\.vestedNet))) + " delivered as shares, "
            + units(Self.sum(vests.map(\.vestedWithheld))) + " withheld for tax"
        tiles = [
            ChartTile(
                label: "Unvested", value: "\(unvested) units",
                detail: hasValue ? "≈ \(money(total.value)) at \(money(total.price))" : nil),
            ChartTile(
                label: "Next vest", value: values.day(LedgerDay(total.nextVestDate ?? "")),
                detail: next),
            ChartTile(
                label: "Vested so far", value: "\(units(vested)) units",
                detail: vests.isEmpty
                    ? nil : (known < vested ? "From recorded vests · " : "") + shares),
        ]
        let made = read.awards.map {
            Self.award($0, currency: currency, today: today, values: values)
        }
        awards = made.filter { !$0.isFullyVested } + made.filter(\.isFullyVested)
    }

    /// Units of shares added up, exactly. The server sends them award by award and vest by vest,
    /// and the web adds them up the same way.
    private static func sum(_ units: [String?]) -> Money {
        let all = units.compactMap { Money($0)?.decimal }.reduce(Decimal(), +)
        return Money(NSDecimalNumber(decimal: all).stringValue) ?? .nothing
    }

    private static func units(_ vest: Vest) -> String {
        vest.status.value1 == .vested ? vest.vestedGross ?? vest.quantity : vest.quantity
    }

    private static func award(
        _ award: Components.Schemas.AwardOut, currency: String, today: LedgerDay?, values: Values
    ) -> Award {
        let vests = award.vests ?? []
        let isDone = Money(award.vestedQuantity) == Money(award.grantedQuantity)
        let last = vests.last.flatMap { LedgerDay($0.vestDate) }.map { values.day($0) }
        var words = [
            "Granted \(values.day(LedgerDay(award.grantedOn)))",
            "\(values.quantity(award.grantedQuantity)) units",
        ]
        if isDone {
            let all = vests.allSatisfy { $0.status.value1 == .vested }
            words.append("fully vested" + (all ? last.map { " \($0)" } ?? "" : ""))
        } else if let last {
            words.append("schedule through \(last)")
        }
        let left = Money(award.unvestedQuantity).map { !$0.isZero && !$0.isNegative } ?? false
        let toCome =
            award.unvestedKnown
            ? values.quantity(award.unvestedQuantity)
            : left ? "at least \(values.quantity(award.unvestedQuantity))" : "unknown"
        return Award(
            id: award.id, plan: award.plan, title: award.plan ?? "Equity award",
            namedBy: values.named(
                by: award.planSource?.value1?.rawValue,
                on: values.ledgerDay(award.createdAt)),
            detail: words.joined(separator: " · "),
            progress: isDone
                ? nil : "\(values.quantity(award.vestedQuantity)) vested · \(toCome) to come",
            isFullyVested: isDone,
            rows: rows(
                vests, next: LedgerDay(award.nextVestDate ?? ""), currency: currency,
                today: today, values: values))
    }

    private static func rows(
        _ vests: [Vest], next: LedgerDay?, currency: String, today: LedgerDay?, values: Values
    ) -> [FiguresRow<VestColumn>] {
        guard !vests.isEmpty else { return [] }
        func quantity(_ text: String?) -> HoldingCell {
            text == nil ? .none() : HoldingCell(values.quantity(text), exact: text)
        }
        let rows = vests.map { vest in
            let day = LedgerDay(vest.vestDate)
            let words = HoldingCell(values.day(day), exact: day?.iso)
            var row = FiguresRow<VestColumn>(
                id: vest.id,
                [
                    .day: words, .units: quantity(units(vest)),
                    .status: status(vest, day, next: next, today: today),
                    .withheld: quantity(vest.vestedWithheld),
                    .delivered: quantity(vest.vestedNet),
                    .price: Money(vest.vestedFmv).map {
                        HoldingCell(values.money($0, currency: currency), exact: $0.string)
                    } ?? .none(),
                    .lot: vest.lotId == nil ? .none() : words,
                ])
            row.lot = vest.lotId
            return row
        }
        let done = vests.filter { $0.status.value1 == .vested }
        var total = FiguresRow<VestColumn>(
            id: "total",
            [
                .day: HoldingCell("Total"), .units: quantity(sum(vests.map(units)).string),
                .withheld: quantity(sum(done.map(\.vestedWithheld)).string),
                .delivered: quantity(sum(done.map(\.vestedNet)).string),
            ])
        total.isTotal = true
        return rows + [total]
    }

    private static func status(
        _ vest: Vest, _ day: LedgerDay?, next: LedgerDay?, today: LedgerDay?
    ) -> HoldingCell {
        switch vest.status.value1 {
        case .vested: return HoldingCell("Vested", tone: .positive)
        case .forfeited: return HoldingCell("Forfeited", tone: .secondary)
        default: break
        }
        guard let day, let today else { return HoldingCell("") }
        if day <= today { return HoldingCell("Due, not recorded", tone: .warning) }
        guard day == next else { return HoldingCell("") }
        let days = day.ordinal - today.ordinal
        return HoldingCell("Next · in \(days) \(days == 1 ? "day" : "days")", tone: .accent)
    }
}
