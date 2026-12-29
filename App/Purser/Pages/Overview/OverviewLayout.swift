import SwiftUI

/// Where a group of the Overview stands when there is room for two columns.
enum OverviewColumn: Sendable { case both, leading, trailing }

private struct ColumnKey: LayoutValueKey {
    static let defaultValue = OverviewColumn.both
}

extension View {
    func column(_ column: OverviewColumn) -> some View {
        layoutValue(key: ColumnKey.self, value: column)
    }
}

/// Two columns that become one. The groups keep one order, that of the page read from the top in
/// one column, so the keyboard and VoiceOver go through them alike in both forms.
struct OverviewLayout: Layout {
    /// Between the columns: at the default window size the range buttons just fit in one.
    static let gap = 24.0
    static let spacing = 32.0
    static let leastForTwo = 760.0

    func sizeThatFits(
        proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGSize {
        let width = proposal.width ?? Self.leastForTwo
        return CGSize(width: width, height: frames(subviews, width: width).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        for (view, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    private func frames(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        let isTwo = width >= Self.leastForTwo
        let half = ((width - Self.gap) / 2).rounded(.down)
        // The foot of each column so far.
        var (leading, trailing) = (0.0, 0.0)
        return subviews.map { view in
            let column = isTwo ? view[ColumnKey.self] : .both
            let own = column == .both ? width : half
            let height = view.sizeThatFits(ProposedViewSize(width: own, height: nil)).height
            func below(_ foot: CGFloat) -> CGFloat { foot > 0 ? foot + Self.spacing : 0 }
            switch column {
            case .both:
                let y = below(max(leading, trailing))
                (leading, trailing) = (y + height, y + height)
                return CGRect(x: 0, y: y, width: own, height: height)
            case .leading:
                let y = below(leading)
                leading = y + height
                return CGRect(x: 0, y: y, width: own, height: height)
            case .trailing:
                let y = below(trailing)
                trailing = y + height
                return CGRect(x: width - half, y: y, width: own, height: height)
            }
        }
    }
}
