import Foundation

/// Where things go on a chart. No figure comes from here: a position is never shown as a label.
public enum ChartGeometry {
    /// How near, in points, the pointer must come to a scheduled day for the chart to read it.
    public static let snapDistance = 12.0

    /// The one place where an amount becomes a floating-point number: `value` as a multiple of
    /// `whole`, to place or size a mark. Never format the result.
    public static func position(_ value: Decimal, of whole: Decimal) -> Double {
        whole == 0 ? 0 : NSDecimalNumber(decimal: value / whole).doubleValue
    }

    /// The item nearest `x`. `xs` ascends. Of two at one place, such as today's balance and the
    /// forecast's first day, it is the later.
    public static func nearest(_ xs: [Double], to x: Double) -> Int? {
        var found: Int?
        for (index, candidate) in xs.enumerated() {
            guard let best = found else {
                found = index
                continue
            }
            let (now, before) = (abs(candidate - x), abs(xs[best] - x))
            if now < before || candidate == xs[best] { found = index }
        }
        return found
    }

    /// The item the pointer reads: the nearest scheduled one within `snapDistance`, the later on a
    /// tie, else the nearest of all. `scheduled` holds places in `xs`, ascending.
    public static func snap(_ xs: [Double], to x: Double, scheduled: [Int]) -> Int? {
        var found: Int?
        for index in scheduled where xs.indices.contains(index) {
            let distance = abs(xs[index] - x)
            guard distance <= snapDistance else { continue }
            if let best = found, distance > abs(xs[best] - x) { continue }
            found = index
        }
        return found ?? nearest(xs, to: x)
    }

    /// The next scheduled step from `index`, or the previous. With nothing read yet it is the first
    /// or the last. At an end it stays.
    public static func scheduledStep(
        from index: Int?, forward: Bool, among scheduled: [Int]
    ) -> Int? {
        guard let index else { return forward ? scheduled.first : scheduled.last }
        return forward
            ? scheduled.first { $0 > index } ?? index
            : scheduled.last { $0 < index } ?? index
    }

    /// The values a plot spans: all of them, with room above and below so that a line keeps off the
    /// edges. The room is a share of what the values span. A level line gets a tenth of its value,
    /// at least 1.
    public static func domain(
        _ values: [Decimal], roomBelow: Decimal = Decimal(8) / 100,
        roomAbove: Decimal = Decimal(8) / 100
    ) -> ClosedRange<Decimal> {
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        if low == high {
            let room = max(abs(high) / 10, 1)
            return (low - room)...(high + room)
        }
        return (low - (high - low) * roomBelow)...(high + (high - low) * roomAbove)
    }

    /// The days that get a date under the axis: the start of each month, of each quarter when the
    /// labels would touch, or of each year in a window of more than two years. With one or none, the
    /// window's first day too, and with none its last.
    public static func ticks(
        from first: LedgerDay, to last: LedgerDay, width: Double
    ) -> [LedgerDay] {
        guard first < last else { return [first] }
        let span = last.ordinal - first.ordinal
        var starts: [LedgerDay] = []
        var month = first.monthStart
        while month <= last {
            if month >= first { starts.append(month) }
            month = month.adding(days: 32).monthStart
        }
        if span > 731 {
            starts = starts.filter { $0.month == 1 }
            let every = max(1, Int((Double(starts.count) * tickRoom / width).rounded(.up)))
            starts = starts.filter { $0.year.isMultiple(of: every) }
        } else if Double(starts.count) * tickRoom > width {
            starts = starts.filter { ($0.month - 1).isMultiple(of: 3) }
        }
        let points = { (day: LedgerDay) in Double(day.ordinal - first.ordinal) / Double(span) }
        if starts.isEmpty { return [first, last] }
        if starts.count == 1, points(starts[0]) * width >= tickRoom { starts.insert(first, at: 0) }
        return starts
    }

    /// The width a date under the axis needs.
    static let tickRoom = 48.0
}

/// A line of the value axis.
public struct AxisLine: Hashable, Sendable {
    public enum Edge: Hashable, Sendable { case high, low, between }

    public let value: Decimal
    public let edge: Edge
}

/// The value axis of every chart with days: the highest and lowest value drawn, and at most one
/// round value between them.
public enum ChartAxis {
    /// How near, in points, the round value may come to the other two.
    private static let clear = 18.0

    /// The axis for values from `low` to `high`, drawn `height` points apart.
    public static func lines(low: Decimal, high: Decimal, height: Double) -> [AxisLine] {
        guard low < high else { return [AxisLine(value: high, edge: .high)] }
        let ends = [AxisLine(value: high, edge: .high), AxisLine(value: low, edge: .low)]
        let step = roundValue(between: low, and: high, height: height)
        return ends + (step.map { [AxisLine(value: $0, edge: .between)] } ?? [])
    }

    /// The roundest value between the two: a multiple of the largest 1, 2 or 5 times a power of ten
    /// that keeps clear of both by 18 points and a quarter of the height.
    static func roundValue(between low: Decimal, and high: Decimal, height: Double) -> Decimal? {
        let span = high - low
        guard span > 0, height >= 3 * clear else { return nil }
        let middle = (low + high) / 2
        let room = max(clear / height, 0.25)
        for power in stride(from: 12, through: -6, by: -1) {
            for digit in [5, 2, 1] {
                let unit = Decimal(sign: .plus, exponent: power, significand: Decimal(digit))
                var (multiple, exact) = (Decimal(), middle / unit)
                NSDecimalRound(&multiple, &exact, 0, .plain)
                let value = multiple * unit
                if ChartGeometry.position(value - low, of: span) >= room,
                    ChartGeometry.position(high - value, of: span) >= room
                {
                    return value
                }
            }
        }
        return nil
    }
}

/// Where the parts of a budget bar end, from 0 to 1 of its width. Every bar of a chart has one
/// scale, so that how far each runs past its budget can be compared.
public struct BudgetShape: Hashable, Sendable {
    /// Where the budget ends. 0: a budget of zero has no track.
    public let budget: Double
    public let actual: Double
    /// Where what is scheduled ends, after the actual.
    public let scheduled: Double
    public let pace: Double?

    /// The furthest any bar reaches, as a multiple of its budget: from 1 to 1.5, where a longer bar
    /// is cut.
    public static func scale(
        _ bars: [(budget: Money, actual: Money, scheduled: Money?)]
    ) -> Double {
        let reach = bars.map {
            share($0.actual, of: $0.budget) + share($0.scheduled, of: $0.budget)
        }
        return min(max(reach.max() ?? 1, 1), 1.5)
    }

    public init(budget: Money, actual: Money, scheduled: Money?, pace: Money?, scale: Double) {
        let end = { (multiple: Double) in min(multiple, scale) / scale }
        let spent = Self.share(actual, of: budget)
        let hasTrack = budget.decimal > 0
        self.budget = hasTrack ? end(1) : 0
        self.actual = end(spent)
        self.scheduled = end(spent + Self.share(scheduled, of: budget))
        self.pace = hasTrack ? pace.map { end(Self.share($0, of: budget)) } : nil
    }

    /// The bar runs past its budget, so a mark shows where the budget ends.
    public var runsPast: Bool { budget > 0 && max(actual, scheduled) > budget + 0.001 }

    /// Any amount is past a budget of zero, and fills the bar.
    private static func share(_ part: Money?, of budget: Money) -> Double {
        guard let part, part.decimal > 0 else { return 0 }
        guard budget.decimal > 0 else { return .infinity }
        return ChartGeometry.position(part.decimal, of: budget.decimal)
    }
}
