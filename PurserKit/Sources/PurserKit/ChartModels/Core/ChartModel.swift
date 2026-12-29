/// What a chart says and draws, worked out from one of the server's chart reads. `ChartPlot` draws
/// any of them.
///
/// A model computes no figure: every amount in it is one the read sent.
public protocol ChartModel: Sendable {
    /// The chart in one sentence or a few, for VoiceOver.
    var summary: String { get }
    var tiles: [ChartTile] { get }
    /// Only what is drawn.
    var legend: [LegendKey] { get }
    /// Why there is nothing to draw, or nil.
    var emptyReason: String? { get }
    /// The days or bars the arrow keys visit, in order.
    var steps: [ChartStep] { get }
    var series: [ChartSeries] { get }

    // The rest has a default: a chart without it draws none.

    /// Above the chart, with a word on how it is made: "Balance", "Cash and holdings".
    var title: String { get }
    var titleDetail: String? { get }
    /// The windows the read offers, shortest first, and the one it answered.
    var ranges: [String] { get }
    var range: String? { get }
    var layout: ChartLayout { get }
    /// The step that is read first.
    var firstStep: Int { get }
    var currency: String { get }
    var references: [ChartReference] { get }
    var bands: [ChartBand] { get }
    var marks: [ChartMark] { get }
    /// The distance between two lines at the right edge, named.
    var bracket: ChartBracket? { get }
    /// Sentences under the chart, such as a warning.
    var notes: [ChartNote] { get }
    /// What the lines of the axis stand at: short amounts, unless the chart draws something else.
    func axisLabels(_ lines: [Money], values: Values) -> [String]
}

extension ChartModel {
    public var title: String { "" }
    public var titleDetail: String? { nil }
    public var ranges: [String] { [] }
    public var range: String? { nil }
    public var layout: ChartLayout { .plot }
    public var firstStep: Int { max(steps.count - 1, 0) }
    public var currency: String { "USD" }
    public var references: [ChartReference] { [] }
    public var bands: [ChartBand] { [] }
    public var marks: [ChartMark] { [] }
    public var bracket: ChartBracket? { nil }
    public var notes: [ChartNote] { [] }
    public func axisLabels(_ lines: [Money], values: Values) -> [String] {
        values.axisMoney(lines, currency: currency)
    }
}

/// What a colour means. The view chooses the system colour for it.
public enum ChartTone: Hashable, Sendable {
    /// The accent, quieter: what stands beside the thing that was chosen.
    case faint
    case accent, plain, secondary, positive, negative, warning
    /// What investments are compared with: the first and the second.
    case benchmark, otherBenchmark
    case assetClass(AssetClass)
    /// Another measure on the same axis: the interest beside the balance of a loan.
    case second
}

public struct ChartTile: Hashable, Sendable {
    public let label: String
    public let value: String
    public let tone: ChartTone
    public let detail: String?
    public let detailTone: ChartTone

    public init(
        label: String, value: String, tone: ChartTone = .plain, detail: String? = nil,
        detailTone: ChartTone = .secondary
    ) {
        self.label = label
        self.value = value
        self.tone = tone
        self.detail = detail
        self.detailTone = detailTone
    }
}

public struct LegendKey: Hashable, Sendable {
    public enum Swatch: Hashable, Sendable {
        case line, dashed, longDashed, dotted, band, bar, track, tick, ring
        /// As `ChartSeries.Style.steps`.
        case steps(dash: [Double])
    }

    public let label: String
    public let swatch: Swatch
    public let tone: ChartTone
    public let hint: String?

    public init(_ label: String, swatch: Swatch, tone: ChartTone = .accent, hint: String? = nil) {
        self.label = label
        self.swatch = swatch
        self.tone = tone
        self.hint = hint
    }
}

public struct ChartNote: Hashable, Sendable {
    public let text: String
    public let tone: ChartTone
    public let hint: String?

    public init(_ text: String, tone: ChartTone = .secondary, hint: String? = nil) {
        self.text = text
        self.tone = tone
        self.hint = hint
    }
}

/// Where a point is on the horizontal axis.
public enum ChartPlace: Hashable, Sendable {
    case day(LedgerDay)
    /// The nth bar, from 0.
    case bar(Int)

    /// A whole number to place it by: days since 1970, or the bar's.
    public var x: Int {
        switch self {
        case .day(let day): day.ordinal
        case .bar(let index): index
        }
    }
}

public struct ChartPoint: Hashable, Sendable {
    public let place: ChartPlace
    public let value: Money

    public init(_ place: ChartPlace, _ value: Money) {
        self.place = place
        self.value = value
    }
}

public struct ChartSeries: Hashable, Sendable, Identifiable {
    public enum Style: Hashable, Sendable {
        /// A line, with a light fill under it when `filled`.
        case line(filled: Bool)
        /// Dashed, and level until the day it changes.
        case forecast
        /// Long dashes, for a second line of the same kind.
        case dashed
        case dotted
        case bars
        /// A part of a whole, on top of those before it. The chart spans 0 to 100 percent.
        case stacked
        /// Level until the day it changes, with its own dashes: where more lines than two must be
        /// told apart. Solid without any.
        case steps(dash: [Double])
    }

    public let id: String
    public let name: String
    public let points: [ChartPoint]
    public let style: Style
    public let tone: ChartTone

    public init(
        id: String, name: String, points: [ChartPoint], style: Style, tone: ChartTone = .accent
    ) {
        self.id = id
        self.name = name
        self.points = points
        self.style = style
        self.tone = tone
    }
}

/// One day or bar that can be read and opened.
public struct ChartStep: Hashable, Sendable {
    public let place: ChartPlace
    public let value: Money
    public let card: ChartCard
    /// Something is scheduled that day.
    public let isScheduled: Bool
    /// A click keeps its card open until Escape.
    public let pins: Bool
    public let opens: ChartTarget?
    /// Under the axis, for a bar: "Dec".
    public let axisLabel: String?

    public init(
        place: ChartPlace, value: Money, card: ChartCard, isScheduled: Bool = false,
        pins: Bool = false, opens: ChartTarget? = nil, axisLabel: String? = nil
    ) {
        self.axisLabel = axisLabel
        self.place = place
        self.value = value
        self.card = card
        self.isScheduled = isScheduled
        self.pins = pins
        self.opens = opens
    }
}

/// What is known about one day or bar.
public struct ChartCard: Hashable, Sendable {
    public struct Row: Hashable, Sendable {
        public let label: String
        public let detail: String?
        public let value: String
        public let tone: ChartTone
        /// The value as VoiceOver says it.
        public let spoken: String
        /// The colour the chart draws it in, before its words.
        public let swatch: ChartTone?

        public init(
            _ label: String, _ value: String, detail: String? = nil, tone: ChartTone = .plain,
            spoken: String? = nil, swatch: ChartTone? = nil
        ) {
            self.swatch = swatch
            self.label = label
            self.value = value
            self.detail = detail
            self.tone = tone
            self.spoken = spoken ?? value
        }
    }

    public let title: String
    /// Beside the title: "Forecast".
    public let badge: String?
    public let rows: [Row]
    /// What is scheduled that day.
    public let events: [Row]
    public let notes: [String]

    public init(
        title: String, badge: String? = nil, rows: [Row], events: [Row] = [], notes: [String] = []
    ) {
        self.title = title
        self.badge = badge
        self.rows = rows
        self.events = events
        self.notes = notes
    }

    /// The card in one line.
    public var spoken: String {
        let heading = [title, badge].compactMap { $0 }.joined(separator: ", ")
        let lines = (rows + events).map { row in
            [row.label, row.detail, row.spoken].compactMap { $0 }.joined(separator: ", ")
        }
        return ([heading] + lines + notes).joined(separator: ". ")
    }
}

/// A level line, such as a minimum balance.
public struct ChartReference: Hashable, Sendable {
    public let value: Money
    public let label: String
    public let tone: ChartTone

    public init(_ value: Money, label: String, tone: ChartTone = .warning) {
        self.value = value
        self.label = label
        self.tone = tone
    }
}

/// The range between two amounts, day by day.
public struct ChartBand: Hashable, Sendable {
    public struct Slice: Hashable, Sendable {
        public let place: ChartPlace
        public let low: Money
        public let high: Money

        public init(_ place: ChartPlace, low: Money, high: Money) {
            self.place = place
            self.low = low
            self.high = high
        }
    }

    public let slices: [Slice]
    public let tone: ChartTone
    /// Still to come: drawn lighter.
    public let isAhead: Bool

    public init(_ slices: [Slice], tone: ChartTone = .accent, isAhead: Bool = false) {
        self.slices = slices
        self.tone = tone
        self.isAhead = isAhead
    }
}

/// A day pointed out on the chart.
public struct ChartMark: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// The lowest balance, or the most owed: a ring with its words.
        case extreme
        /// Today: a dot, and a line where a forecast follows.
        case today
        /// A mark under the axis.
        case scheduled
        /// Something happened that day: a small ring, whose words are in the day's card.
        case event
    }

    public let kind: Kind
    public let place: ChartPlace
    public let value: Money
    public let label: String?
    public let tone: ChartTone

    public init(
        _ kind: Kind, at place: ChartPlace, value: Money, label: String? = nil,
        tone: ChartTone = .accent
    ) {
        self.kind = kind
        self.place = place
        self.value = value
        self.label = label
        self.tone = tone
    }
}

public struct ChartBracket: Hashable, Sendable {
    public let from: Money
    public let to: Money
    public let label: String
    public let tone: ChartTone

    public init(from: Money, to: Money, label: String, tone: ChartTone) {
        self.from = from
        self.to = to
        self.label = label
        self.tone = tone
    }
}

public enum ChartLayout: Hashable, Sendable {
    /// Points or upright bars over a horizontal axis.
    case plot
    /// A named bar per row, across the chart. The rows of all groups are the steps, in order.
    case rows([ChartRowGroup])
}

public struct ChartRowGroup: Hashable, Sendable {
    /// Nil when it is the only group.
    public let heading: String?
    public let rows: [ChartRow]

    public init(heading: String? = nil, rows: [ChartRow]) {
        self.heading = heading
        self.rows = rows
    }
}

public struct ChartRow: Hashable, Sendable {
    public enum Bar: Hashable, Sendable {
        /// From 0 to 1 of the width.
        case share(Double)
        /// The actual against its budget. `scheduledTone` is that of what is still to come.
        case budget(BudgetShape, scheduledTone: ChartTone)
    }

    public let label: String
    public let value: String
    public let valueTone: ChartTone
    public let bar: Bar
    public let barTone: ChartTone
    /// The row in words.
    public let hint: String

    public init(
        label: String, value: String, valueTone: ChartTone = .secondary, bar: Bar,
        barTone: ChartTone = .accent, hint: String
    ) {
        self.label = label
        self.value = value
        self.valueTone = valueTone
        self.bar = bar
        self.barTone = barTone
        self.hint = hint
    }
}
