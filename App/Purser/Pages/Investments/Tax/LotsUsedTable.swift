import AppKit
import PurserKit
import SwiftUI

/// The lots an estimate would use: as tall as its rows up to a limit, and scrolling from there.
struct LotsUsedTable: NSViewControllerRepresentable {
    let rows: [TaxModel.Row]
    @Environment(\.tableDefaults) private var defaults

    private static let columns: [(column: TaxColumn, kind: ColumnKind, width: CGFloat)] = [
        (.bought, .text, 200), (.shares, .amount, 80), (.gain, .amount, 110), (.term, .text, 100),
    ]

    func makeNSViewController(context: Context) -> TaxLists.Table {
        let table = TaxLists.Table(
            name: "tax.estimate",
            columns: Self.columns.map { column, kind, width in
                var made = TaxCells.column(column, kind)
                made.width = width
                return made
            }, defaults: defaults)
        table.table.setAccessibilityLabel("Lots It Uses")
        table.exportName = "Lots It Uses"
        table.rowWords = (one: "lot", many: "lots")
        table.typeSelect = { $0.cells[.bought]?.text ?? "" }
        table.spoken = { $0.spoken(Self.columns.map { ($0.column, $0.column.title) }) }
        return table
    }

    func updateNSViewController(_ table: TaxLists.Table, context: Context) {
        guard table.given != rows else { return }
        Self.fill(table, rows)
    }

    /// The figures get the room they need, and the words at the end what is left.
    static func fill(_ table: TaxLists.Table, _ rows: [TaxModel.Row]) {
        _ = TaxCells.fit(table, to: rows)
        for column in table.table.tableColumns { column.width = column.minWidth }
        table.table.sizeLastColumnToFit()
        table.setRows(rows)
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsViewController: TaxLists.Table, context: Context
    ) -> CGSize? {
        // The heading, the lines, and the count at the foot.
        CGSize(width: proposal.width ?? 520, height: min(CGFloat(rows.count) * 24 + 56, 160))
    }
}
