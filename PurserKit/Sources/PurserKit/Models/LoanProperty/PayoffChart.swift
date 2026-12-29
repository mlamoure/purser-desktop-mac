import Foundation

/// The balance owed and the interest paid, over the whole life of a loan: what was recorded up to
/// today, then each way to pay it off.
public struct PayoffChart: ChartModel {
    /// A line of the chart, drawn twice: once for the balance, once for the interest.
    struct Line: Hashable, Sendable {
        let id: String
        let label: String
        let dash: [Double]
        let points: [LoanPayoff.Point]
        let curve: LoanPayoff.Curve?

        /// Where it stands on a day. Past its payoff it stays at its end; past its last day
        /// without one it says nothing.
        func on(_ day: LedgerDay) -> LoanPayoff.Point? {
            guard let curve else { return points.first { $0.date == day } }
            guard let last = points.last else { return nil }
            if let payoff = curve.payoff, day > payoff, points.count > 1 { return last }
            return day > last.date ? nil : points.last { $0.date <= day }
        }

        var end: LoanPayoff.Point? {
            guard id != "original", points.count > 1, let last = points.last,
                last.date == curve?.payoff
            else { return nil }
            return last
        }
    }

    /// Solid is what happened. The rest differ by their dashes, never by colour alone.
    private static let dashes: [String: [Double]] = [
        "history": [], "scheduled": [11, 4], "required": [6, 4], "what_if": [4, 3, 1, 3],
        "original": [1, 4],
    ]

    let lines: [Line]
    public let steps: [ChartStep]
    public let firstStep: Int
    public let currency: String
    public let summary: String
    public let marks: [ChartMark]

    public init(_ payoff: LoanPayoff, values: Values) {
        currency = payoff.currency
        let curves: [(String, LoanPayoff.Curve?)] = [
            ("history", nil),
            // Without a schedule it is the required payments' line once more.
            ("scheduled", payoff.hasSchedule ? payoff.curves.scheduled : nil),
            ("required", payoff.curves.required), ("what_if", payoff.curves.whatIf),
            ("original", payoff.curves.original),
        ]
        let lines = curves.compactMap { id, curve -> Line? in
            let points = id == "history" ? payoff.history : curve?.points ?? []
            guard !points.isEmpty else { return nil }
            return Line(
                id: id, label: values.choice(.loanCurve, id), dash: Self.dashes[id] ?? [],
                points: points, curve: curve)
        }
        self.lines = lines

        let days = Set(lines.flatMap { $0.points.map(\.date) }).sorted()
        steps = days.compactMap { day in
            Self.step(day, lines: lines, payoff: payoff, values: values)
        }
        firstStep = steps.lastIndex { $0.place.x <= payoff.asOf.ordinal } ?? 0

        let today = ChartPlace.day(payoff.asOf)
        marks =
            [ChartMark(.today, at: today, value: payoff.owed, label: "Today")]
            + lines.compactMap(\.end).flatMap { end in
                [
                    ChartMark(.event, at: .day(end.date), value: end.owed),
                    ChartMark(.event, at: .day(end.date), value: end.interest, tone: .second),
                ]
            }
        let ends = lines.filter { $0.curve != nil }.map { line in
            "\(line.label): projected payoff \(values.payoffMonth(line.curve?.payoff))."
        }
        summary = (["Loan payoff and balance history."] + ends).joined(separator: " ")
    }

    /// Up to today what was recorded stands against the original schedule, and after it every way
    /// to go on.
    private static func step(
        _ day: LedgerDay, lines: [Line], payoff: LoanPayoff, values: Values
    ) -> ChartStep? {
        let isPast = day <= payoff.asOf
        let shown = lines.filter {
            isPast ? ["history", "original"].contains($0.id) : $0.id != "history"
        }
        func money(_ money: Money) -> String { values.money(money, currency: payoff.currency) }
        let rows = shown.map { line -> ChartCard.Row in
            guard let point = line.on(day) else {
                return .init(line.label, Values.missing, spoken: "not known")
            }
            return .init(
                line.label, money(point.owed), detail: "\(money(point.interest)) interest",
                spoken: "balance \(money(point.owed))")
        }
        guard let value = shown.lazy.compactMap({ $0.on(day)?.owed }).first else { return nil }
        return ChartStep(
            place: .day(day), value: value, card: ChartCard(title: values.day(day), rows: rows),
            opens: day < payoff.asOf ? .day(day) : nil)
    }

    public var title: String { "Payoff" }
    public var emptyReason: String? { steps.count > 1 ? nil : "No balance is recorded yet." }
    public var tiles: [ChartTile] { [] }
    /// Two rows of the page's own: the balance's lines and the interest's.
    public var legend: [LegendKey] { [] }

    public func legend(ofInterest: Bool) -> [LegendKey] {
        lines.map {
            LegendKey(
                $0.label, swatch: .steps(dash: $0.dash), tone: ofInterest ? .second : .accent)
        }
    }

    public var series: [ChartSeries] {
        // What was recorded lies over the rest.
        lines.reversed().flatMap { line in
            [
                ChartSeries(
                    id: "\(line.id)-interest", name: "\(line.label), interest",
                    points: line.points.map { ChartPoint(.day($0.date), $0.interest) },
                    style: .steps(dash: line.dash), tone: .second),
                ChartSeries(
                    id: line.id, name: line.label,
                    points: line.points.map { ChartPoint(.day($0.date), $0.owed) },
                    style: .steps(dash: line.dash)),
            ]
        }
    }
}
