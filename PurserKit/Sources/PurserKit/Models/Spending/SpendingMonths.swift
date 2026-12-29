/// Month by month: a bar for each month, those of the period in the accent colour. Opening one
/// opens its month.
struct SpendingMonths: ChartModel {
    /// The category the bars are of, or nil for all spending.
    let category: String?
    let steps: [ChartStep]
    let summary: String
    private let isInPeriod: [Bool]

    static let all = "Spending"

    init(
        _ read: SpendingSummary, months: [LedgerDay], category: String?, range: SpendingRange,
        values: Values
    ) {
        self.category = category
        let what = category ?? Self.all
        let totals = Dictionary(
            read.groups.map { ($0.key, $0.total) }, uniquingKeysWith: { $1 })
        // A name for each of more months would not fit.
        let isDense = months.count > 24
        steps = months.enumerated().map { index, month in
            // The server lists no month without spending.
            let total = totals[String(month.iso.prefix(7))] ?? Money("0")!
            let isJanuary = month.month == 1
            let label =
                isDense
                ? (isJanuary ? String(month.year) : "")
                : values.month(month, short: true, year: index == 0 || isJanuary)
            return ChartStep(
                place: .bar(index), value: total,
                card: ChartCard(
                    title: values.month(month),
                    rows: [
                        .init(
                            what, values.money(total, currency: SpendingRow.currency),
                            spoken: values.spokenMoney(total, currency: SpendingRow.currency))
                    ]),
                opens: .day(month), axisLabel: label)
        }
        isInPeriod = months.map(range.covers)
        let span = "\(what) by month\(Self.span(months, values).map { ", \($0)" } ?? "")."
        summary = "\(span) The period is \(values.period(range.start, range.end))."
    }

    /// `December 2025 to November 2026`
    static func span(_ months: [LedgerDay], _ values: Values) -> String? {
        guard let first = months.first, let last = months.last else { return nil }
        return "\(values.month(first)) to \(values.month(last))"
    }

    var title: String { "Month by month" }
    var tiles: [ChartTile] { [] }
    var legend: [LegendKey] { [] }

    var emptyReason: String? {
        if steps.contains(where: { !$0.value.isZero && !$0.value.isNegative }) { return nil }
        return category.map { "No \($0) spending in these months." }
            ?? "No spending in these months."
    }

    var series: [ChartSeries] {
        func bars(_ id: String, _ tone: ChartTone, inPeriod: Bool) -> ChartSeries {
            ChartSeries(
                id: id, name: category ?? Self.all,
                points: zip(steps, isInPeriod).filter { $1 == inPeriod }.map {
                    ChartPoint($0.0.place, $0.0.value)
                }, style: .bars, tone: tone)
        }
        return [
            bars("other months", .faint, inPeriod: false),
            bars("period", .accent, inPeriod: true),
        ]
    }
}

/// Income, spending and what is left over, each with its change from the period before.
enum SpendingFigures {
    static func tiles(_ read: SpendingRead, previousName: String, values: Values) -> [ChartTile] {
        let tiles = read.tiles
        func money(_ money: Money, _ sign: Values.SignStyle = .automatic) -> String {
            values.money(money, currency: SpendingRow.currency, sign: sign)
        }
        func change(_ change: Money?) -> String? {
            change.map { values.change($0, currency: SpendingRow.currency, from: previousName) }
        }
        let share = tiles.leftOverPercent.map {
            values.percent(String($0), places: 0) + " of income"
        }
        let left = [share, change(tiles.previous?.leftOverChange)].compactMap(\.self)
        return [
            ChartTile(
                label: "Income", value: money(tiles.income),
                detail: change(tiles.previous?.incomeChange)),
            ChartTile(
                label: "Spending", value: money(tiles.spending),
                detail: change(tiles.previous?.spendingChange)),
            ChartTile(
                label: "Left over", value: money(tiles.leftOver, .always),
                tone: tiles.leftOver.isZero ? .plain : tiles.leftOver.gainTone,
                detail: left.isEmpty ? nil : left.joined(separator: " · ")),
        ]
    }

    /// `Balance adjustments, not counted as spending: $4.17 (1 transaction)`
    static func adjustments(_ read: SpendingRead, values: Values) -> String? {
        guard let made = read.balanceAdjustments, made.transactionCount > 0 else { return nil }
        let total = values.money(made.total, currency: SpendingRow.currency)
        let count = values.count(made.transactionCount, "transaction", "transactions")
        return "Balance adjustments, not counted as spending: \(total) (\(count))"
    }
}
