/// Each line of a budget against what was spent or received.
struct BudgetModel: ChartModel {
    let read: BudgetRead
    let values: Values
    let steps: [ChartStep]
    let layout: ChartLayout
    private let runsPast: Bool

    init(_ read: BudgetRead, values: Values) {
        self.read = read
        self.values = values
        let groups = read.groups.filter { !$0.bars.isEmpty }
        let bars = groups.flatMap(\.bars)
        let scale = BudgetShape.scale(
            bars.map { ($0.budget, $0.actual, $0.scheduledRemaining) })
        func shape(_ bar: BudgetRead.Bar) -> BudgetShape {
            BudgetShape(
                budget: bar.budget, actual: bar.actual, scheduled: bar.scheduledRemaining,
                pace: bar.expectedToDate, scale: scale)
        }
        runsPast = bars.contains { shape($0).runsPast }
        layout = .rows(
            groups.map { group in
                ChartRowGroup(
                    heading: groups.count > 1 ? group.label : nil,
                    rows: group.bars.map { Self.row($0, shape($0), values) })
            })
        steps = bars.enumerated().map { index, bar in
            ChartStep(
                place: .bar(index), value: bar.actual, card: Self.card(bar, values),
                opens: .category(bar.category))
        }
    }

    var title: String { "Budget against actual" }
    var firstStep: Int { 0 }
    var tiles: [ChartTile] { [] }
    var emptyReason: String? { steps.isEmpty ? "No lines for this period yet." : nil }

    var summary: String {
        let counts = read.counts
        var text = "\(title), \(values.period(read.start, read.end)): "
        text += values.count(counts.bars, "line", "lines")
        if counts.over > 0 { text += ", \(counts.over) over" }
        if counts.projectedOver > 0 { text += ", \(counts.projectedOver) projected to go over" }
        return text + "."
    }

    var legend: [LegendKey] {
        guard emptyReason == nil else { return [] }
        var keys = [
            LegendKey("Budget", swatch: .track, tone: .secondary),
            LegendKey("Actual", swatch: .bar),
        ]
        if read.legend.scheduled { keys.append(LegendKey("Scheduled to come", swatch: .band)) }
        if read.legend.paced {
            keys.append(
                LegendKey(
                    "Where spending would be at an even pace", swatch: .dotted, tone: .plain))
        }
        if read.counts.over > 0 {
            keys.append(LegendKey("Over budget", swatch: .bar, tone: .negative))
        }
        if read.counts.projectedOver > 0 {
            keys.append(
                LegendKey(
                    "Projected over: scheduled bills would take it past the budget",
                    swatch: .band, tone: .warning))
        }
        if runsPast {
            keys.append(
                LegendKey(
                    "Where the budget ends, on a bar that runs past it", swatch: .tick,
                    tone: .plain))
        }
        return keys
    }

    var series: [ChartSeries] {
        guard !steps.isEmpty else { return [] }
        return [
            ChartSeries(
                id: "actual", name: "Actual", points: steps.map { ChartPoint($0.place, $0.value) },
                style: .bars)
        ]
    }

    private static func isOver(_ bar: BudgetRead.Bar) -> Bool {
        bar.kind == "expense" && bar.state == "over"
    }

    /// What there is to say of a line. More income than planned is good news.
    private static func state(_ bar: BudgetRead.Bar) -> (words: String, tone: ChartTone)? {
        switch (bar.kind, bar.state) {
        case (_, "above_plan"): ("Above plan", .positive)
        case ("expense", "over"): ("Over", .negative)
        case ("expense", "projected_over"): ("Projected over", .warning)
        default: nil
        }
    }

    private static func row(_ bar: BudgetRead.Bar, _ shape: BudgetShape, _ values: Values)
        -> ChartRow
    {
        let whole = { (money: Money) in values.money(money, currency: "USD", places: 0) }
        let money = { (money: Money) in values.money(money, currency: "USD") }
        let done = bar.kind == "income" ? "received" : "spent"
        var words = ["\(bar.name): \(money(bar.actual)) \(done) of \(money(bar.budget))"]
        if let scheduled = bar.scheduledRemaining, scheduled.decimal > 0 {
            words.append("\(money(scheduled)) scheduled to come")
        }
        if let expected = bar.expectedToDate {
            words.append("\(money(expected)) expected by today")
        }
        if let state = state(bar) { words.append(state.words.lowercased()) }
        let tone: ChartTone = isOver(bar) ? .negative : .accent
        return ChartRow(
            label: bar.name, value: "\(whole(bar.actual)) of \(whole(bar.budget))",
            valueTone: isOver(bar) ? .negative : .secondary,
            bar: .budget(
                shape,
                scheduledTone: bar.kind == "expense" && bar.state == "projected_over"
                    ? .warning : tone),
            barTone: tone, hint: words.joined(separator: ", "))
    }

    private static func card(_ bar: BudgetRead.Bar, _ values: Values) -> ChartCard {
        func row(_ label: String, _ money: Money) -> ChartCard.Row {
            .init(
                label, values.money(money, currency: "USD"),
                spoken: values.spokenMoney(money, currency: "USD"))
        }
        var rows = [
            row(bar.kind == "income" ? "Received" : "Spent", bar.actual),
            row("Budget", bar.budget),
        ]
        if let scheduled = bar.scheduledRemaining, scheduled.decimal > 0 {
            rows.append(row("Scheduled to come", scheduled))
        }
        if let expected = bar.expectedToDate { rows.append(row("Expected by today", expected)) }
        return ChartCard(title: bar.name, badge: state(bar)?.words, rows: rows)
    }
}
