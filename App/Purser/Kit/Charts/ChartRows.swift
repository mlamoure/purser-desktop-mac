import PurserKit
import SwiftUI

/// A chart of named bars, one to a row.
struct ChartRows: View {
    let groups: [ChartRowGroup]
    @Binding var reading: ChartReading
    let onClick: () -> Void

    private struct Item: Identifiable {
        let id: Int
        let row: ChartRow
    }

    private struct Section: Identifiable {
        let id: Int
        let heading: String?
        let items: [Item]
    }

    /// The rows with their steps' numbers, which run on from group to group.
    private var sections: [Section] {
        var next = 0
        return groups.enumerated().map { index, group in
            defer { next += group.rows.count }
            return Section(
                id: index, heading: group.heading,
                items: group.rows.enumerated().map { Item(id: next + $0, row: $1) })
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(sections) { section in
                if let heading = section.heading {
                    Text(heading)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.top, section.id == 0 ? 0 : 8)
                        .padding(.horizontal, 6)
                }
                ForEach(section.items, content: item)
            }
        }
    }

    private func item(_ item: Item) -> some View {
        let isRead = reading.index == item.id
        return BudgetBar(row: item.row)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                isRead ? Color(nsColor: .quaternarySystemFill) : .clear, in: .rect(cornerRadius: 5)
            )
            .contentShape(.rect)
            .help(item.row.hint)
            .onHover { isInside in
                if isInside {
                    reading.point(atStep: item.id)
                } else if reading.index == item.id {
                    reading.point(atStep: nil)
                }
            }
            .onTapGesture {
                reading.point(atStep: item.id)
                onClick()
            }
    }
}

/// A name, its amounts and one bar: an actual against its budget, or a share of a whole.
struct BudgetBar: View {
    let row: ChartRow

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(row.label).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Text(row.value).monospacedDigit().fixedSize()
                    .foregroundStyle(row.valueTone.wordColor)
            }
            Canvas(renderer: draw).frame(height: 14)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(row.hint)
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        let track = CGRect(x: 0, y: 2, width: size.width, height: 10)
        func part(_ start: Double, _ end: Double, _ color: Color) {
            let rect = CGRect(
                x: start * size.width, y: track.minY, width: max(0, end - start) * size.width,
                height: track.height)
            context.fill(Path(rect), with: .color(color))
        }
        func tick(_ x: Double, _ style: StrokeStyle) {
            let x = min(max(x * size.width, 1), size.width - 1)
            var path = Path()
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(path, with: .color(ChartTone.plain.color), style: style)
        }
        let empty = ChartWeights(contrast).track
        let bar = row.barTone.color
        switch row.bar {
        case .share(let share):
            let layer = context
            context.clip(to: Path(roundedRect: track, cornerRadius: 3))
            part(0, 1, empty)
            part(0, share, bar)
            context = layer
        case .budget(let shape, let scheduledTone):
            let end = max(shape.budget, shape.actual, shape.scheduled)
            let layer = context
            context.clip(
                to: Path(
                    roundedRect: CGRect(
                        x: 0, y: track.minY, width: end * size.width, height: track.height),
                    cornerRadius: 3))
            part(0, shape.budget, empty)
            part(shape.actual, shape.scheduled, scheduledTone.color.opacity(0.4))
            part(0, shape.actual, bar)
            context = layer
            let budget = CGRect(
                x: 0.25, y: track.minY + 0.25, width: max(0, shape.budget * size.width - 0.5),
                height: track.height - 0.5)
            if !shape.runsPast, shape.budget > 0 {
                context.stroke(
                    Path(roundedRect: budget, cornerRadius: 3),
                    with: .color(ChartWeights(contrast).trackEdge), lineWidth: 0.5)
            }
            if shape.runsPast { tick(shape.budget, StrokeStyle(lineWidth: 1.5)) }
            if let pace = shape.pace { tick(pace, StrokeStyle(lineWidth: 2, dash: [3, 2])) }
        }
    }
}
