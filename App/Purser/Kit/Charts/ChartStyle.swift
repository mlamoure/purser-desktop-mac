import PurserKit
import SwiftUI

extension ChartTone {
    /// The system's colour for it. Under the system's Multicolour setting the accent is Purser's
    /// green.
    var color: Color {
        switch self {
        case .accent: .accentColor
        case .faint: .accentColor.opacity(0.35)
        case .plain: Color(nsColor: .labelColor)
        case .secondary: Color(nsColor: .secondaryLabelColor)
        case .positive: Color(nsColor: .systemGreen)
        case .negative: Color(nsColor: .systemRed)
        case .warning: Color(nsColor: .systemOrange)
        case .second: Color(nsColor: .systemPurple)
        case .benchmark: Color(nsColor: .systemPurple)
        case .otherBenchmark: Color(nsColor: .systemBrown)
        case .assetClass(let one): Color(nsColor: one.color)
        }
    }

    /// How a solid line that is compared with another is broken where colour may not be the only thing
    /// that tells them apart (System Settings › Accessibility › Display).
    func dash(withoutColor: Bool) -> [CGFloat] {
        guard withoutColor else { return [] }
        return switch self {
        case .second, .benchmark: [6, 2, 1, 2]
        case .otherBenchmark: [1, 2]
        default: []
        }
    }

    /// The same for words, which need more contrast than an area or a line.
    var wordColor: Color {
        switch self {
        case .positive: .readableGreen
        case .negative: .readableRed
        case .warning: .readableOrange
        default: color
        }
    }
}

extension AssetClass {
    /// One colour everywhere. Green and red stay for gains and losses.
    var color: NSColor {
        switch self {
        case .usStocks: .systemBlue
        case .internationalStocks: .systemTeal
        case .bonds: .systemIndigo
        case .cash: .systemYellow
        case .realEstate: .systemOrange
        case .commodities: .systemBrown
        case .crypto: .systemPurple
        case .other: .systemGray
        case .unclassified: .tertiaryLabelColor
        }
    }
}

/// How heavily a chart is drawn: heavier with Increase Contrast.
struct ChartWeights {
    let line: Double
    let thin: Double
    let fill: Double
    let band: Double
    let grid: Color
    /// The empty part of a bar, and its edge.
    let track: Color
    let trackEdge: Color

    init(_ contrast: ColorSchemeContrast) {
        let isIncreased = contrast == .increased
        line = isIncreased ? 2.5 : 1.75
        thin = isIncreased ? 1.5 : 1
        fill = isIncreased ? 0.3 : 0.18
        band = isIncreased ? 0.4 : 0.22
        grid = Color(nsColor: isIncreased ? .secondaryLabelColor : .separatorColor)
        track = Color(nsColor: isIncreased ? .tertiaryLabelColor : .quaternaryLabelColor)
        trackEdge = Color(nsColor: isIncreased ? .labelColor : .tertiaryLabelColor)
    }
}

/// The figures above a chart.
struct ChartTiles: View {
    let tiles: [ChartTile]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 28) { content }
            VStack(alignment: .leading, spacing: 8) { content }
        }
    }

    private var content: some View {
        ForEach(tiles, id: \.label) { tile in
            VStack(alignment: .leading, spacing: 1) {
                Text(tile.label).font(.subheadline).foregroundStyle(.secondary)
                Text(tile.value)
                    .font(.title3.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(tile.tone.wordColor)
                if let detail = tile.detail {
                    Text(detail).font(.subheadline).monospacedDigit()
                        .foregroundStyle(tile.detailTone.wordColor)
                }
            }
            .fixedSize()
            .accessibilityElement(children: .combine)
        }
    }
}

/// The same figures as one line of words, where the chart shares the page with a table.
struct ChartFigures: View {
    let tiles: [ChartTile]

    var body: some View {
        FlowLayout(spacing: 20, lineSpacing: 4) {
            ForEach(tiles, id: \.label) { tile in
                HStack(spacing: 5) {
                    Text(tile.label).foregroundStyle(.secondary)
                    Text(tile.value).fontWeight(.semibold).foregroundStyle(tile.tone.wordColor)
                    // A warning is always read; the rest says what the chart shows.
                    if let detail = tile.detail, tile.detailTone == .negative {
                        Text(detail).foregroundStyle(tile.detailTone.wordColor)
                    }
                }
                .fixedSize()
                .help(tile.detail ?? "")
                .accessibilityElement(children: .combine)
                .accessibilityHint(tile.detailTone == .negative ? "" : tile.detail ?? "")
            }
        }
        .font(.subheadline)
        .monospacedDigit()
    }
}

/// What the lines and marks stand for, and under it what the chart warns of.
struct ChartLegend: View {
    let keys: [LegendKey]

    var body: some View {
        FlowLayout(spacing: 16, lineSpacing: 4) {
            ForEach(keys, id: \.label) { key in
                HStack(spacing: 6) {
                    ChartSwatch(swatch: key.swatch, tone: key.tone)
                    Text(key.label)
                }
                .help(key.hint ?? "")
                .accessibilityElement(children: .ignore)
                // On the Mac an element without a trait has no role either.
                .accessibilityAddTraits(.isStaticText)
                .accessibilityLabel(key.label)
                .accessibilityHint(key.hint ?? "")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
}

struct ChartSwatch: View {
    let swatch: LegendKey.Swatch
    let tone: ChartTone
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor

    private var isDashedOwnWay: Bool { if case .steps = swatch { true } else { false } }

    var body: some View {
        Canvas { context, size in
            let color = GraphicsContext.Shading.color(tone.color)
            var line = Path()
            line.move(to: CGPoint(x: 0, y: size.height / 2))
            line.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            var upright = Path()
            upright.move(to: CGPoint(x: size.width / 2, y: 0))
            upright.addLine(to: CGPoint(x: size.width / 2, y: size.height))
            let bar = Path(
                roundedRect: CGRect(x: 0, y: 1, width: size.width, height: size.height - 2),
                cornerRadius: 2)
            switch swatch {
            case .line:
                context.stroke(
                    line, with: color,
                    style: StrokeStyle(lineWidth: 2, dash: tone.dash(withoutColor: withoutColor)))
            case .dashed:
                context.stroke(line, with: color, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
            case .longDashed:
                context.stroke(line, with: color, style: StrokeStyle(lineWidth: 2, dash: [7, 2]))
            case .dotted:
                context.stroke(
                    upright, with: color, style: StrokeStyle(lineWidth: 2, dash: [3, 2]))
            case .band:
                context.fill(
                    bar, with: .color(tone.color.opacity(ChartWeights(contrast).band * 1.6)))
            case .bar: context.fill(bar, with: color)
            case .track:
                let weights = ChartWeights(contrast)
                context.fill(bar, with: .color(weights.track))
                context.stroke(bar, with: .color(weights.trackEdge), lineWidth: 0.5)
            case .steps(let dash):
                context.stroke(
                    line, with: color,
                    style: StrokeStyle(lineWidth: 2, dash: dash.map { CGFloat($0) }))
            case .tick: context.stroke(upright, with: color, lineWidth: 1.5)
            case .ring:
                let ring = CGRect(
                    x: size.width / 2 - 4, y: size.height / 2 - 4, width: 8, height: 8)
                context.stroke(Path(ellipseIn: ring), with: color, lineWidth: 1.5)
            }
        }
        // Dashes are told apart only when a few of them are there.
        .frame(width: isDashedOwnWay ? 30 : 16, height: 10)
    }
}

/// Lays its views in lines, as words in a paragraph.
struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(
            width: places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        for (view, place) in zip(subviews, arrange(subviews, width: bounds.width)) {
            view.place(
                at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY),
                proposal: ProposedViewSize(place.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var (x, y, line) = (0.0, 0.0, 0.0)
        return subviews.map { view in
            var size = view.sizeThatFits(.unspecified)
            if size.width > width {
                size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            }
            if x > 0, x + size.width > width {
                (x, y, line) = (0, y + line + lineSpacing, 0)
            }
            defer {
                x += size.width + spacing
                line = max(line, size.height)
            }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}
