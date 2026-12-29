/// The largest categories of a period, and the rest in one bar.
struct SpendingModel: ChartModel {
    let read: SpendingRead
    let values: Values
    let steps: [ChartStep]

    static let rest = "Everything else"

    init(_ read: SpendingRead, values: Values) {
        self.read = read
        self.values = values
        var steps = read.bars.enumerated().map { index, bar in
            var rows = [Self.amount("Spending", bar.total, values)]
            if let share = values.share(bar.share, of: bar.total) {
                rows.append(.init("Share", share.label))
            }
            rows.append(.init("Transactions", String(bar.transactionCount)))
            if let previous = bar.previous {
                rows.append(Self.amount("Previous period", previous, values))
            }
            if let change = bar.change {
                rows.append(Self.amount("Change", change, values, .always))
            }
            return ChartStep(
                place: .bar(index), value: bar.total,
                card: ChartCard(title: bar.name, rows: rows), opens: .category(bar.key))
        }
        if let rest = read.everythingElse {
            var rows = [Self.amount("Spending", rest.total, values)]
            if let share = values.share(rest.share, of: rest.total) {
                rows.append(.init("Share", share.label))
            }
            // It is no category, so there is nothing to open.
            steps.append(
                ChartStep(
                    place: .bar(steps.count), value: rest.total,
                    card: ChartCard(title: Self.rest, rows: rows)))
        }
        self.steps = steps
    }

    private static func amount(
        _ label: String, _ money: Money, _ values: Values, _ sign: Values.SignStyle = .automatic
    ) -> ChartCard.Row {
        .init(
            label, values.money(money, currency: "USD", sign: sign),
            spoken: values.spokenMoney(money, currency: "USD", sign: sign))
    }

    var title: String { "Spending" }
    var firstStep: Int { 0 }
    var legend: [LegendKey] { [] }
    var emptyReason: String? { steps.isEmpty ? "No spending in this period." : nil }

    private func money(_ money: Money, _ sign: Values.SignStyle = .automatic) -> String {
        values.money(money, currency: currency, sign: sign)
    }

    var summary: String {
        let period = values.period(read.start, read.end)
        guard let largest = read.bars.first else {
            return "Spending, \(period): \(emptyReason ?? money(read.total))"
        }
        return "Spending, \(period): \(money(read.total)). "
            + "Largest: \(largest.name), \(money(largest.total))."
    }

    var tiles: [ChartTile] {
        let tiles = read.tiles
        let before = tiles.previous
        func change(_ change: Money?) -> String? {
            guard let change, let start = read.previousStart, let end = read.previousEnd else {
                return nil
            }
            return values.change(change, currency: currency, from: values.period(start, end))
        }
        let share = tiles.leftOverPercent.map {
            values.percent(String($0), places: 0) + " of income"
        }
        let left = [share, change(before?.leftOverChange)].compactMap { $0 }
        return [
            ChartTile(
                label: "Income", value: money(tiles.income), detail: change(before?.incomeChange)),
            ChartTile(
                label: "Spending", value: money(tiles.spending),
                detail: change(before?.spendingChange)),
            ChartTile(
                label: "Left over", value: money(tiles.leftOver, .always),
                tone: tiles.leftOver.isZero ? .plain : tiles.leftOver.gainTone,
                detail: left.isEmpty ? nil : left.joined(separator: " · ")),
        ]
    }

    var series: [ChartSeries] {
        guard !steps.isEmpty else { return [] }
        return [
            ChartSeries(
                id: "spending", name: title, points: steps.map { ChartPoint($0.place, $0.value) },
                style: .bars)
        ]
    }

    var layout: ChartLayout {
        let shares = read.bars.map(\.share) + (read.everythingElse.map { [$0.share] } ?? [])
        let rows = zip(steps, shares).map { step, share in
            // A small amount still shows.
            let percent = step.value.isNegative || step.value.isZero ? 0 : max(share ?? 0, 1)
            return ChartRow(
                label: step.card.title, value: money(step.value), valueTone: .plain,
                bar: .share(Double(min(percent, 100)) / 100),
                barTone: step.opens == nil ? .secondary : .accent, hint: step.card.spoken)
        }
        return .rows([ChartRowGroup(rows: rows)])
    }
}
