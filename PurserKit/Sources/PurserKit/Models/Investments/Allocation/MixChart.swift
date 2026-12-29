import PurserAPI

/// The asset mix over a period: the share of each class on each day, one on top of another.
struct MixChart: ChartModel {
    let steps: [ChartStep]
    let series: [ChartSeries]
    let legend: [LegendKey]
    let summary: String
    let currency: String

    init(_ read: MixHistoryRead, currency: String, values: Values) {
        self.currency = currency
        let days = read.points.compactMap { point in
            LedgerDay(point.date).map { ($0, point.classes.additionalProperties, point.total) }
        }
        /// The height of a class on a day. One that is not above nothing has none.
        func height(_ found: Components.Schemas.MixPointClassOut?) -> Money {
            guard let share = Money(found?.barShare), !share.isNegative else { return .nothing }
            return share
        }
        let drawn = AssetClass.allCases.filter { one in
            days.contains { !height($0.1[one.rawValue]).isZero }
        }
        steps = days.map { day, classes, total in
            let rows = AssetClass.allCases.compactMap { one -> ChartCard.Row? in
                guard let found = classes[one.rawValue], let value = Money(found.value),
                    !value.isZero
                else { return nil }
                let share = values.shareText(found.share)
                return ChartCard.Row(
                    one.title(values),
                    "\(values.money(value, currency: currency)) · \(share)",
                    spoken: "\(values.spokenMoney(value, currency: currency)), \(share)",
                    swatch: .assetClass(one))
            }
            return ChartStep(
                place: .day(day), value: height(drawn.first.flatMap { classes[$0.rawValue] }),
                card: ChartCard(
                    title: values.day(day), badge: values.money(Money(total), currency: currency),
                    rows: rows))
        }
        let isDrawn = days.count > 1
        series =
            isDrawn
            ? drawn.map { one in
                ChartSeries(
                    id: one.rawValue, name: one.title(values),
                    points: days.map { ChartPoint(.day($0.0), height($0.1[one.rawValue])) },
                    style: .stacked, tone: .assetClass(one))
            } : []
        let ended = AssetClass.allCases.compactMap { one -> (AssetClass, String)? in
            guard let share = read.endShares.additionalProperties[one.rawValue],
                Money(share)?.isZero == false
            else { return nil }
            return (one, "\(one.title(values)) \(values.shareText(share))")
        }
        legend = ended.map { LegendKey($1, swatch: .bar, tone: .assetClass($0)) }
        let what = "Share of each asset class over the period."
        summary =
            isDrawn && !ended.isEmpty
            ? "\(what) At the end: \(ended.map(\.1).joined(separator: ", "))." : what
    }

    var title: String { "Mix over time" }
    var tiles: [ChartTile] { [] }
    var emptyReason: String? { series.isEmpty ? "No mix for this period." : nil }

    func axisLabels(_ lines: [Money], values: Values) -> [String] {
        lines.map { values.plainPercent($0.string) }
    }
}
