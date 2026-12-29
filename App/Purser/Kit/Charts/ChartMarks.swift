import Charts
import PurserKit
import SwiftUI

/// What a chart draws. It does not know what is being read, so the pointer never makes it draw.
struct ChartMarks: View, Equatable {
    let model: any ChartModel
    let scale: ChartScale
    let size: CGSize
    @Binding var plot: CGRect

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor
    @Environment(\.values) private var values

    nonisolated static func == (one: Self, other: Self) -> Bool {
        one.scale == other.scale && one.size == other.size && one.model.steps == other.model.steps
            && one.model.references == other.model.references
            && one.model.summary == other.model.summary
    }

    private var weights: ChartWeights { ChartWeights(contrast) }
    private var hasMarkRow: Bool { model.hasMarkRow }

    var body: some View {
        Chart {
            bands
            ForEach(model.series) { line($0) }
            levels
            marks
        }
        .chartLegend(.hidden)
        .chartXScale(
            domain: scale.places,
            range: .plotDimension(startPadding: scale.leading, endPadding: scale.trailing)
        )
        .chartYScale(domain: scale.amounts)
        .chartXAxis(.hidden)
        .chartYAxis { axis }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                let frame = proxy.plotFrame.map { geometry[$0] } ?? .zero
                Color.clear.onChange(of: frame, initial: true) { plot = frame }
            }
            .allowsHitTesting(false)
        }
        // Where `ChartDates` goes, under the marks of the scheduled days.
        .padding(.bottom, ChartScale.dateRow + (hasMarkRow ? ChartScale.markRow : 0))
    }

    // MARK: Axes

    private var axis: some AxisContent {
        let height = size.height - ChartScale.dateRow - (hasMarkRow ? ChartScale.markRow : 0)
        let lines = ChartAxis.lines(low: scale.lowest, high: scale.highest, height: height)
        let labels = model.axisLabels(lines.compactMap { Money("\($0.value)") }, values: values)
        return AxisMarks(position: .leading, values: lines.map(\.value)) { value in
            AxisGridLine(stroke: StrokeStyle(lineWidth: weights.thin / 2))
                .foregroundStyle(weights.grid)
            AxisValueLabel {
                if labels.count == lines.count {
                    Text(labels[value.index])
                        .font(.subheadline).monospacedDigit().foregroundStyle(
                            ChartTone.secondary.color)
                }
            }
        }
    }

    // MARK: Marks

    /// Of the room from one bar to the next.
    private static let halfBar = 0.36

    private var bands: some ChartContent {
        ForEach(Array(model.bands.enumerated()), id: \.offset) { index, band in
            ForEach(band.slices, id: \.place) { slice in
                AreaMark(
                    x: .value("Day", Double(slice.place.x)),
                    yStart: .value("Low", slice.low.decimal),
                    yEnd: .value("High", slice.high.decimal),
                    series: .value("Band", "band \(index)")
                )
                .interpolationMethod(.stepEnd)
                .foregroundStyle(
                    band.tone.color.opacity(band.isAhead ? weights.band / 2 : weights.band))
            }
        }
    }

    /// A line is red below zero. The colour changes exactly at zero, wherever that is on the plot.
    private func ink(_ tone: ChartTone, opacity: Double = 1) -> AnyShapeStyle {
        let color = tone.color.opacity(opacity)
        let below = ChartTone.negative.color.opacity(opacity)
        guard tone == .accent, scale.lowest < 0 else { return AnyShapeStyle(color) }
        guard scale.crossesZero else { return AnyShapeStyle(below) }
        let zero = ChartGeometry.position(
            scale.amounts.upperBound, of: scale.amounts.upperBound - scale.amounts.lowerBound)
        return AnyShapeStyle(
            LinearGradient(
                stops: [
                    .init(color: color, location: 0), .init(color: color, location: zero),
                    .init(color: below, location: zero), .init(color: below, location: 1),
                ], startPoint: .top, endPoint: .bottom))
    }

    @ChartContentBuilder private func line(_ series: ChartSeries) -> some ChartContent {
        switch series.style {
        case .bars:
            ForEach(series.points, id: \.self) { point in
                // From edge to edge: on an axis of numbers a bar has no width of its own.
                let place = Double(point.place.x)
                RectangleMark(
                    xStart: .value("Start", place - Self.halfBar),
                    xEnd: .value("End", place + Self.halfBar), yStart: .value("Zero", Decimal(0)),
                    yEnd: .value("Amount", point.value.decimal)
                )
                .clipShape(.rect(cornerRadius: 3))
                .foregroundStyle(series.tone.color)
            }
        case .line(let isFilled):
            let base = scale.crossesZero ? 0 : scale.amounts.lowerBound
            let fill = ink(series.tone, opacity: weights.fill)
            if isFilled {
                ForEach(series.points, id: \.self) { point in
                    AreaMark(
                        x: .value("Day", Double(point.place.x)), yStart: .value("Base", base),
                        yEnd: .value("Amount", point.value.decimal),
                        series: .value("Line", "fill \(series.id)")
                    )
                    .interpolationMethod(.monotone)
                    .foregroundStyle(fill)
                    .alignsMarkStylesWithPlotArea()
                }
            }
            stroke(
                series, .monotone,
                StrokeStyle(
                    lineWidth: weights.line, lineJoin: .round,
                    dash: series.tone.dash(withoutColor: withoutColor)))
        case .stacked:
            ForEach(series.points, id: \.self) { point in
                AreaMark(
                    x: .value("Day", Double(point.place.x)),
                    y: .value("Share", point.value.decimal),
                    series: .value("Part", series.id), stacking: .standard
                )
                .foregroundStyle(series.tone.color)
            }
        case .dashed:
            stroke(
                series, .monotone, StrokeStyle(lineWidth: weights.line, dash: [9, 3]))
        case .forecast:
            stroke(
                series, .stepEnd, StrokeStyle(lineWidth: weights.line, dash: [5, 3]))
        case .dotted:
            stroke(
                series, .stepEnd, StrokeStyle(lineWidth: weights.line * 0.8, dash: [4, 4]))
        case .steps(let dash):
            stroke(
                series, .stepEnd,
                StrokeStyle(lineWidth: weights.line, dash: dash.map { CGFloat($0) }))
        }
    }

    private func stroke(
        _ series: ChartSeries, _ shape: InterpolationMethod,
        _ style: StrokeStyle
    ) -> some ChartContent {
        let ink = ink(series.tone)
        return ForEach(series.points, id: \.self) { point in
            LineMark(
                x: .value("Day", Double(point.place.x)),
                y: .value("Amount", point.value.decimal), series: .value("Line", series.id)
            )
            .interpolationMethod(shape)
            .lineStyle(style)
            .foregroundStyle(ink)
            .alignsMarkStylesWithPlotArea()
        }
    }

    @ChartContentBuilder private var levels: some ChartContent {
        if scale.crossesZero {
            RuleMark(y: .value("Zero", Decimal(0)))
                .lineStyle(StrokeStyle(lineWidth: weights.thin))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
        }
        ForEach(model.references, id: \.self) { reference in
            RuleMark(y: .value("Level", reference.value.decimal))
                .lineStyle(StrokeStyle(lineWidth: weights.thin * 1.25, dash: [2, 3]))
                .foregroundStyle(reference.tone.color)
                .annotation(position: .top, alignment: .trailing, spacing: 1) {
                    label(reference.label, reference.tone)
                }
        }
    }

    @ChartContentBuilder private var marks: some ChartContent {
        ForEach(model.marks.filter { $0.kind != .scheduled }, id: \.self) { mark in
            let x = PlottableValue.value("Day", Double(mark.place.x))
            if mark.kind == .today {
                RuleMark(x: x)
                    .lineStyle(StrokeStyle(lineWidth: weights.thin, dash: [2, 2]))
                    .foregroundStyle(weights.grid)
                PointMark(x: x, y: .value("Amount", mark.value.decimal))
                    .symbolSize(36).foregroundStyle(mark.tone.color)
            } else if mark.kind == .event {
                PointMark(x: x, y: .value("Amount", mark.value.decimal))
                    .symbol(.circle.strokeBorder(lineWidth: 1.5)).symbolSize(45)
                    .foregroundStyle(mark.tone.color)
            } else {
                PointMark(x: x, y: .value("Amount", mark.value.decimal))
                    .symbol(.circle.strokeBorder(lineWidth: 2)).symbolSize(70)
                    .foregroundStyle(mark.tone.color)
                    .annotation(
                        position: scale.marksLowest ? .bottom : .top, spacing: 2,
                        overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))
                    ) { label(mark.label ?? "", mark.tone == .accent ? .plain : mark.tone) }
            }
        }
    }

    /// Text over a line stays readable.
    private func label(_ text: String, _ tone: ChartTone) -> some View {
        Text(text)
            .font(.subheadline).monospacedDigit()
            .foregroundStyle(tone.wordColor)
            .padding(.horizontal, 3)
            .background(
                Color(nsColor: .windowBackgroundColor).opacity(0.75), in: .rect(cornerRadius: 3))
    }
}
