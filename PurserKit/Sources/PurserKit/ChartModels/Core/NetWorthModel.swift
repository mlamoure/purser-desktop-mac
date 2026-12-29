struct NetWorthModel: ChartModel {
    let read: NetWorthRead
    let values: Values
    let steps: [ChartStep]

    init(_ read: NetWorthRead, values: Values) {
        self.read = read
        self.values = values
        steps = read.points.map { point in
            ChartStep(
                place: .day(point.date), value: point.value,
                card: ChartCard(
                    title: values.day(point.date),
                    rows: [
                        .init(
                            "Net worth", values.money(point.value, currency: "USD"),
                            tone: point.value.isNegative ? .negative : .plain,
                            spoken: values.spokenMoney(point.value, currency: "USD"))
                    ]),
                opens: .day(point.date))
        }
    }

    var title: String { "Net worth" }
    var ranges: [String] { Values.offeredRanges(read.ranges) }
    var range: String? { read.range }
    var legend: [LegendKey] { [] }

    var emptyReason: String? {
        if read.historyStart == nil {
            return "No transactions yet: net worth history starts with the first one."
        }
        return read.points.count < 2 ? "Not enough history yet to draw a trend." : nil
    }

    private func money(_ money: Money, _ sign: Values.SignStyle = .automatic) -> String {
        values.money(money, currency: currency, sign: sign)
    }

    var summary: String {
        guard emptyReason == nil, let first = read.points.first, let last = read.points.last else {
            return emptyReason ?? title
        }
        return "Net worth \(values.changePhrase(read.range, from: first.date)): "
            + "\(money(first.value)) on \(values.day(first.date)) to "
            + "\(money(last.value)) on \(values.day(last.date))."
    }

    /// The change beside its percent, which the server leaves out from 1,000%.
    var tiles: [ChartTile] {
        let tiles = read.tiles
        var change: String?
        if emptyReason == nil, let first = read.points.first {
            let percent = tiles.changePercent.map { " (\(values.signedPercent($0)))" } ?? ""
            change =
                "\(money(tiles.change, .always))\(percent) "
                + values.changePhrase(read.range, from: first.date)
        }
        return [
            ChartTile(
                label: title, value: money(tiles.netWorth), detail: change,
                detailTone: tiles.change.gainTone),
            ChartTile(label: "Assets", value: money(tiles.assets)),
            ChartTile(label: "Liabilities", value: money(tiles.liabilities), tone: .negative),
        ]
    }

    var series: [ChartSeries] {
        guard emptyReason == nil else { return [] }
        return [
            ChartSeries(
                id: "net-worth", name: title,
                points: read.points.map { ChartPoint(.day($0.date), $0.value) },
                style: .line(filled: true))
        ]
    }
}
