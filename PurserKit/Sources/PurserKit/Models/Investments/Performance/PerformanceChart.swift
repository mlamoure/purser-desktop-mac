import PurserAPI

/// What the chart of a period draws.
public enum PerformanceChartMode: String, CaseIterable, Sendable {
    case value, growth

    public var title: String {
        switch self {
        case .value: "Value"
        case .growth: "Growth %"
        }
    }
}

/// Investments over a period: their value against the money put in and against what the same
/// deposits would have become elsewhere, or their growth beside that of others.
struct PerformanceChart: ChartModel {
    let steps: [ChartStep]
    let series: [ChartSeries]
    let legend: [LegendKey]
    let summary: String
    let currency: String
    let bracket: ChartBracket?
    private let mode: PerformanceChartMode

    static let own = "Your investments"
    private static let tones: [ChartTone] = [.benchmark, .otherBenchmark]

    init(_ read: PerfRead, mode: PerformanceChartMode, currency: String, values: Values) {
        self.mode = mode
        self.currency = currency
        let isGrowth = mode == .growth
        func words(_ value: Money) -> String {
            isGrowth ? values.growth(value) : values.money(value, currency: currency)
        }
        func spoken(_ value: Money) -> String {
            isGrowth ? words(value) : values.spokenMoney(value, currency: currency)
        }
        func row(
            _ label: String, _ value: Money?, tone: ChartTone = .plain, swatch: ChartTone? = nil
        ) -> ChartCard.Row {
            ChartCard.Row(
                label, value.map(words) ?? Values.missing, tone: tone,
                spoken: value.map(spoken) ?? "not known", swatch: swatch)
        }
        let days = (read.series ?? []).compactMap { point in
            LedgerDay(point.date).map { ($0, point) }
        }
        let compared = read.benchmarks.map { values.benchmark($0.symbol) }
        // Of a benchmark's two figures the first is its value and the second its growth.
        func figure(_ point: Components.Schemas.PerfPointOut, _ index: Int) -> Money? {
            guard point.benchmarks.indices.contains(index),
                point.benchmarks[index].indices.contains(isGrowth ? 1 : 0)
            else { return nil }
            return Money(point.benchmarks[index][isGrowth ? 1 : 0])
        }

        steps = days.compactMap { day, point in
            guard let value = Money(isGrowth ? point.growth : point.value) else { return nil }
            var rows = [row(isGrowth ? Self.own : "Value", value, swatch: .accent)]
            if !isGrowth {
                rows.append(row(ValueChart.putInWords, Money(point.putIn), swatch: .secondary))
                let gain = Money(point.gain)
                rows.append(
                    ChartCard.Row(
                        "Gain", values.money(gain, currency: currency, sign: .always),
                        tone: gain?.tone ?? .plain,
                        spoken: values.spokenMoney(gain, currency: currency, sign: .always)))
            }
            for (index, name) in compared.enumerated() {
                rows.append(row(name, figure(point, index), swatch: Self.tone(index)))
            }
            return ChartStep(
                place: .day(day), value: value, card: ChartCard(title: values.day(day), rows: rows))
        }

        let isDrawn = steps.count > 1
        let others = compared.enumerated().map { index, name in
            ChartSeries(
                id: "benchmark \(index)", name: name,
                points: days.compactMap { day, point in
                    figure(point, index).map { ChartPoint(.day(day), $0) }
                }, style: index == 0 ? .line(filled: false) : .dashed, tone: Self.tone(index))
        }
        let putIn = ChartSeries(
            id: "put in", name: ValueChart.putInWords,
            points: days.compactMap { day, point in
                Money(point.putIn).map { ChartPoint(.day(day), $0) }
            }, style: .dotted, tone: .secondary)
        series =
            isDrawn
            ? (isGrowth ? [] : [putIn]) + others.filter { $0.points.count > 1 } + [
                ChartSeries(
                    id: "own", name: Self.own,
                    points: steps.map { ChartPoint($0.place, $0.value) },
                    style: .line(filled: !isGrowth))
            ] : []

        let gain = Money(read.figures?.gain)
        if !isGrowth, isDrawn, let gain, !gain.isZero, let value = steps.last?.value,
            let start = putIn.points.last?.value
        {
            bracket = ChartBracket(
                from: value, to: start,
                label: values.money(gain, currency: currency, sign: .always, places: 0) + " gain",
                tone: gain.tone)
        } else {
            bracket = nil
        }

        var keys: [LegendKey] = []
        let own = read.figures?.investmentReturn.value
        keys.append(
            LegendKey(
                isGrowth && own != nil
                    ? "\(Self.own) \(values.plainPercent(own, sign: true))" : Self.own,
                swatch: .line))
        for (index, benchmark) in read.benchmarks.enumerated() where benchmark.endValue != nil {
            let name = compared[index]
            let last = days.last.flatMap { figure($0.1, index) }
            let ended = last.map { " " + values.growth($0) } ?? ""
            keys.append(
                LegendKey(
                    isGrowth ? name + ended : "\(name), same deposits",
                    swatch: index == 0 ? .line : .longDashed, tone: Self.tone(index),
                    hint: isGrowth
                        ? nil
                        : "What the same deposits, on the same days, would be worth in \(name)."))
        }
        if !isGrowth {
            keys.append(
                LegendKey(
                    ValueChart.putInWords, swatch: .dashed, tone: .secondary,
                    hint: ValueChart.putInMeaning))
        }
        legend = keys

        let what =
            isGrowth
            ? "Growth of your investments and the benchmarks."
            : "Your investments' value against the starting value plus money added and the "
                + "benchmarks."
        let ends = [steps.first, steps.last].compactMap(\.self).map { step in
            "\(spoken(step.value)) on \(step.card.title)"
        }
        summary =
            isDrawn
            ? "\(what) \(ends.joined(separator: ", "))."
                + (isGrowth
                    ? ""
                    : " \(values.spokenMoney(gain, currency: currency, sign: .always)) gain.")
            : what
    }

    static func tone(_ index: Int) -> ChartTone { tones[min(index, tones.count - 1)] }

    var title: String { "Performance" }
    var tiles: [ChartTile] { [] }

    var emptyReason: String? {
        guard series.isEmpty else { return nil }
        return mode == .growth ? "No growth line for this period." : "No value in this period."
    }

    func axisLabels(_ lines: [Money], values: Values) -> [String] {
        mode == .growth
            ? lines.map(values.growth) : values.axisMoney(lines, currency: currency)
    }
}
