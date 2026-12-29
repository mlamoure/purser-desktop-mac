import PurserKit
import SwiftUI

/// What is known of one day, beside it on the chart.
struct ChartCardView: View {
    let card: ChartCard
    var isPinned = false

    static let width = 280.0

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(card.title).fontWeight(.semibold)
                Spacer(minLength: 8)
                if let badge = card.badge { Text(badge).foregroundStyle(.secondary) }
            }
            ForEach(card.rows, id: \.self) { row in
                line(row, label: .secondary)
            }
            if !card.events.isEmpty {
                Divider()
                // Two bills can be alike in every word.
                ForEach(Array(card.events.enumerated()), id: \.offset) { _, event in
                    line(event, label: .primary)
                }
            }
            ForEach(card.notes, id: \.self) { Text($0).foregroundStyle(.secondary) }
        }
        .font(.subheadline)
        .padding(10)
        .frame(width: Self.width, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .controlBackgroundColor))
                .strokeBorder(isPinned ? Color.accentColor : Color(nsColor: .separatorColor))
                .shadow(color: Color(nsColor: .shadowColor).opacity(0.18), radius: 6, y: 2)
        }
    }

    private func line(_ row: ChartCard.Row, label: HierarchicalShapeStyle) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let swatch = row.swatch {
                RoundedRectangle(cornerRadius: 2).fill(swatch.color).frame(width: 8, height: 8)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(row.label).foregroundStyle(label)
                if let detail = row.detail { Text(detail).foregroundStyle(.secondary) }
            }
            .lineLimit(2)
            Spacer(minLength: 0)
            Text(row.value).monospacedDigit().fixedSize().foregroundStyle(row.tone.wordColor)
        }
    }
}
