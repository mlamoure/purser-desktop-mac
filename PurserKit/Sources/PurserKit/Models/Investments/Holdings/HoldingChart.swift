import PurserAPI

/// What a holding's chart draws.
public enum HoldingChartMode: String, CaseIterable, Sendable {
    case price, growth, value

    public func title(_ values: Values) -> String { values.choice(.chartMode, rawValue) }
}

/// One holding over a period: its price, its growth beside what it is compared with, or the value
/// of the person's shares, with a ring on each day shares were bought or sold.
struct HoldingChart: ChartModel {
    let steps: [ChartStep]
    let series: [ChartSeries]
    let marks: [ChartMark]
    let legend: [LegendKey]
    let summary: String
    let currency: String
    private let mode: HoldingChartMode

    init(
        _ read: PerfRead, mode: HoldingChartMode, symbol: String, isCrypto: Bool, currency: String,
        values: Values
    ) {
        self.mode = mode
        self.currency = currency
        func words(_ value: Money) -> String {
            switch mode {
            case .price where isCrypto: values.coinPrice(value, currency: currency)
            case .growth: values.growth(value)
            default: values.money(value, currency: currency)
            }
        }
        func spoken(_ value: Money) -> String {
            mode == .growth || (mode == .price && isCrypto)
                ? words(value) : values.spokenMoney(value, currency: currency)
        }
        let name =
            switch mode {
            case .price: "\(symbol) price"
            case .growth: symbol
            case .value: "Value of your \(symbol)"
            }
        let days = (read.series ?? []).compactMap { point in
            LedgerDay(point.date).map { ($0, point) }
        }
        let drawn = days.compactMap { day, point -> (LedgerDay, Money, PerfPoint)? in
            let text =
                switch mode {
                case .price: point.price
                case .growth: point.securityGrowth
                case .value: Optional(point.value)
                }
            return Money(text).map { (day, $0, point) }
        }
        let compared = mode == .growth ? read.benchmarks.map(\.symbol) : []
        // The second of a benchmark's two figures is its growth.
        func growth(_ point: PerfPoint, _ index: Int) -> Money? {
            guard point.benchmarks.indices.contains(index),
                point.benchmarks[index].indices.contains(1)
            else { return nil }
            return Money(point.benchmarks[index][1])
        }

        // What was bought or sold, by the first day drawn from it on.
        var changes: [Int: [String]] = [:]
        for change in read.holding?.changes ?? [] {
            guard let day = LedgerDay(change.date), let amount = Money(change.amount),
                let index = drawn.firstIndex(where: { $0.0 >= day })
            else { continue }
            let size = values.money(amount, currency: currency, sign: .never)
            changes[index, default: []].append(
                "\(amount.isNegative ? "Sold" : "Bought") \(size) on \(values.day(day))")
        }

        steps = drawn.enumerated().map { index, day in
            let rows =
                [ChartCard.Row(name, words(day.1), spoken: spoken(day.1))]
                + compared.enumerated().map { place, symbol in
                    ChartCard.Row(
                        values.benchmark(symbol),
                        growth(day.2, place).map(values.growth) ?? Values.missing,
                        tone: .secondary)
                }
            return ChartStep(
                place: .day(day.0), value: day.1,
                card: ChartCard(
                    title: values.day(day.0), rows: rows, notes: changes[index] ?? []))
        }
        let lines = compared.enumerated().map { place, symbol in
            ChartSeries(
                id: "benchmark \(place)", name: values.benchmark(symbol),
                points: days.compactMap { day, point in
                    growth(point, place).map { ChartPoint(.day(day), $0) }
                }, style: place == 0 ? .line(filled: false) : .dotted, tone: .secondary)
        }.filter { $0.points.count > 1 }
        series =
            drawn.count > 1
            ? lines + [
                ChartSeries(
                    id: "holding", name: name, points: drawn.map { ChartPoint(.day($0.0), $0.1) },
                    style: .line(filled: mode != .growth))
            ] : []
        marks =
            drawn.count > 1
            ? changes.keys.sorted().map {
                ChartMark(.event, at: .day(drawn[$0].0), value: drawn[$0].1)
            } : []

        // Growth ends in a figure worth reading without the pointer.
        func ended(_ name: String, _ last: Money?) -> String {
            mode == .growth
                ? [name, last.map(values.growth)].compactMap(\.self).joined(separator: " ") : name
        }
        legend =
            [LegendKey(ended(name, drawn.last?.1), swatch: .line)]
            + lines.map { line in
                LegendKey(
                    ended(line.name, line.points.last?.value),
                    swatch: line.style == .dotted ? .dashed : .line, tone: .secondary)
            }
            + (marks.isEmpty ? [] : [LegendKey("Bought or sold", swatch: .ring)])

        let what =
            switch mode {
            case .price: "\(symbol)'s price over the period."
            case .growth: "Growth of \(symbol) over the period."
            case .value: "The value of your \(symbol) over the period."
            }
        let ends = [drawn.first, drawn.last].compactMap(\.self).map {
            "\(spoken($0.1)) on \(values.day($0.0))"
        }
        summary = ([what] + (drawn.count > 1 ? [ends.joined(separator: ", ") + "."] : []))
            .joined(separator: " ")
    }

    private typealias PerfPoint = Components.Schemas.PerfPointOut

    var title: String { "Performance" }
    var tiles: [ChartTile] { [] }

    var emptyReason: String? {
        guard series.isEmpty else { return nil }
        return switch mode {
        case .price: "No prices for this period."
        case .growth: "No total-return data for this period."
        case .value: "No value in this period."
        }
    }

    func axisLabels(_ lines: [Money], values: Values) -> [String] {
        mode == .growth
            ? lines.map(values.growth) : values.axisMoney(lines, currency: currency)
    }
}
