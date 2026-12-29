import PurserKit
import SwiftUI

/// A chart over days or names, and over it what the pointer or the keyboard reads.
struct ChartCanvas: View {
    let model: any ChartModel
    @Binding var reading: ChartReading
    let onClick: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var size = CGSize(width: 600, height: ChartPlot.fullHeight)
    /// Where the plot is, inside its axes.
    @State private var plot = CGRect.zero

    var body: some View {
        let scale = ChartScale(model, height: size.height)
        ChartMarks(model: model, scale: scale, size: size, plot: $plot)
            .equatable()
            .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
            .overlay(alignment: .topLeading) { if plot.width > 0 { over(scale) } }
    }

    private func over(_ scale: ChartScale) -> some View {
        let xs = reading.steps.map { scale.x($0.place, in: plot) }
        return ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(.rect)
                .onContinuousHover { phase in
                    if case .active(let point) = phase {
                        reading.point(at: point.x, xs)
                    } else {
                        reading.point(at: nil, xs)
                    }
                }
                .gesture(
                    SpatialTapGesture().onEnded { tap in
                        // A click elsewhere lets go of the day that was kept.
                        if reading.isPinned { _ = reading.close() }
                        reading.point(at: tap.location.x, xs)
                        onClick()
                    })
            Group {
                ChartDates(model: model, scale: scale, plot: plot)
                markRow(scale, xs)
                if let bracket = model.bracket { self.bracket(bracket, scale) }
                if let step = reading.step, let index = reading.index {
                    if model.isByDay {
                        guide(at: CGPoint(x: xs[index], y: scale.y(step.value, in: plot)))
                    }
                    ChartCardView(card: step.card, isPinned: reading.isPinned)
                        .fixedSize()
                        .offset(x: cardX(xs[index]), y: plot.minY + 4)
                }
            }
            .allowsHitTesting(false)
        }
    }

    /// The day that is read: a line through it, solid while its card stays.
    private func guide(at point: CGPoint) -> some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: CGPoint(x: point.x, y: plot.minY))
                path.addLine(to: CGPoint(x: point.x, y: plot.maxY))
            }
            .stroke(
                ChartTone.plain.color,
                style: StrokeStyle(
                    lineWidth: ChartWeights(contrast).thin, dash: reading.isPinned ? [] : [3, 2]))
            Circle().fill(ChartTone.plain.color).frame(width: 7, height: 7).position(point)
        }
    }

    /// Under the plot: the word at today's line, to its left, and a mark for each scheduled day, all
    /// of them to its right.
    @ViewBuilder private func markRow(_ scale: ChartScale, _ xs: [Double]) -> some View {
        if let today = model.marks.first(where: { $0.kind == .today }) {
            Text(today.label ?? "")
                .font(.subheadline).foregroundStyle(ChartTone.secondary.color)
                .frame(width: 80, height: ChartScale.markRow, alignment: .trailing)
                .offset(x: scale.x(today.place, in: plot) - 83, y: plot.maxY)
        }
        ForEach(reading.scheduled, id: \.self) { index in
            Capsule()
                .fill(index == reading.index ? ChartTone.plain.color : ChartTone.accent.color)
                .frame(width: 4, height: 10)
                .position(x: xs[index], y: plot.maxY + ChartScale.markRow / 2)
        }
    }

    /// Beside the day, on the side with room.
    private func cardX(_ x: Double) -> Double {
        let gap = 12.0
        let isInside = x + gap + ChartCardView.width <= size.width
        return isInside ? x + gap : max(0, x - gap - ChartCardView.width)
    }

    @ViewBuilder private func bracket(_ bracket: ChartBracket, _ scale: ChartScale) -> some View {
        let x = plot.maxX - ChartScale.bracketRoom + 6
        let ends = [bracket.from, bracket.to].map { scale.y($0, in: plot) }.sorted()
        let width = ChartScale.bracketRoom - 16
        Path { path in
            path.move(to: CGPoint(x: x, y: ends[0]))
            path.addLine(to: CGPoint(x: x + 5, y: ends[0]))
            path.addLine(to: CGPoint(x: x + 5, y: ends[1]))
            path.addLine(to: CGPoint(x: x, y: ends[1]))
        }
        .stroke(bracket.tone.color, lineWidth: ChartWeights(contrast).thin * 1.5)
        Text(bracket.label)
            .font(.subheadline.weight(.medium)).monospacedDigit()
            .foregroundStyle(bracket.tone.wordColor)
            .frame(width: width, alignment: .leading)
            .position(x: x + 10 + width / 2, y: (ends[0] + ends[1]) / 2)
    }
}
