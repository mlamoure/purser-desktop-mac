import AppKit
import Observation
import PurserKit
import SwiftUI

/// The tables of the tax view. They belong to the page and not to its views, so that a selection
/// outlives a redraw and the page's commands can ask for it.
@MainActor @Observable final class TaxLists {
    typealias Row = TaxModel.Row
    typealias Table = TableController<Row>

    @ObservationIgnored let turning: Table
    /// The holdings with their lots, or the lots.
    @ObservationIgnored let unsold: Table
    @ObservationIgnored let sold: Table
    /// How much room a table needs, which changes with its rows and as holdings are opened.
    private(set) var turningSize = CGSize.zero
    private(set) var unsoldSize = CGSize.zero
    private(set) var soldSize = CGSize.zero

    @ObservationIgnored var onSelect: () -> Void = {}
    /// What the amounts are in, for a file.
    @ObservationIgnored var currency: (Table) -> String? = { _ in nil }
    @ObservationIgnored var onOpen: (Row) -> Void = { _ in }
    @ObservationIgnored var onPreview: (Row, Table) -> Void = { _, _ in }
    @ObservationIgnored var menu: ([Row]) -> NSMenu? = { _ in nil }

    init(defaults: UserDefaults) {
        turning = Table(
            name: "tax.turning",
            columns: [
                Self.column(.holding, width: 110), Self.column(.account, width: 170),
                Self.column(.shares, .amount, width: 90), Self.column(.gain, .amount, width: 110),
                Self.column(.longFrom, .date, width: 190),
            ], fitted: true, defaults: defaults)
        unsold = Table(
            name: "tax.unsold",
            columns: [
                Self.column(.holding, width: 260), Self.column(.account, width: 140),
                Self.column(.costBasis, .amount, width: 100),
                Self.column(.value, .amount, width: 100),
                Self.column(.shortTerm, .amount, width: 100),
                Self.column(.longTerm, .amount, width: 100), Self.column(.lots, width: 130),
            ], children: \.children, fitted: true, defaults: defaults)
        sold = Table(
            name: "tax.sold",
            columns: [
                Self.column(.sold, .date, width: 100), Self.column(.holding, width: 80),
                Self.column(.account, width: 130), Self.column(.shares, .amount, width: 80),
                Self.column(.proceeds, .amount, width: 95),
                Self.column(.costBasis, .amount, width: 95), Self.column(.gain, .amount, width: 95),
                Self.column(.term, width: 80), Self.column(.washSale, .amount, width: 85),
                Self.column(.bought, .date, width: 100),
            ], fitted: true, defaults: defaults)
        setUp(turning, "Turning Long-Term Soon", rows: ("lot", "lots"), Self.turningColumns)
        setUp(unsold, "Not Sold Yet", rows: ("row", "rows"), Self.unsoldColumns)
        setUp(sold, "Sold", rows: ("sale", "sales"), Self.soldColumns)
        offerRows()
    }

    static let turningColumns: [TaxColumn] = [.holding, .account, .shares, .gain, .longFrom]
    static let unsoldColumns: [TaxColumn] = [
        .holding, .account, .costBasis, .value, .shortTerm, .longTerm, .lots,
    ]
    static let soldColumns: [TaxColumn] = [
        .sold, .holding, .account, .shares, .proceeds, .costBasis, .gain, .term, .washSale, .bought,
    ]

    private func setUp(
        _ table: Table, _ label: String, rows: (one: String, many: String), _ columns: [TaxColumn]
    ) {
        table.table.setAccessibilityLabel(label)
        table.table.intercellSpacing.width = 8
        table.exportName = label
        table.rowWords = rows
        table.isTotal = \.isTotal
        table.typeSelect = { $0.cells[.holding]?.text ?? "" }
        table.spoken = { [weak table] row in
            // The headings as they stand: the last one has two names.
            row.spoken(
                columns.map { column in
                    let shown = table?.table.tableColumn(withIdentifier: .init(column.rawValue))
                    return (column, shown?.title ?? column.title)
                })
        }
        table.onSelect = { [weak self] _ in self?.onSelect() }
        table.onOpen = { [weak self] in self?.onOpen($0) }
        table.onPreview = { [weak self, weak table] row in
            if let table { self?.onPreview(row, table) }
        }
        table.rowMenu = { [weak self] in self?.menu($0) }
    }

    private static func column(
        _ column: TaxColumn, _ kind: ColumnKind = .text, width: CGFloat
    ) -> TableColumn<Row> {
        var made = TaxCells.column(column, kind, sortable: true)
        made.width = width
        let usual = TaxCells.order(column, kind)
        // The lots of a holding keep their order, the oldest first.
        made.order = { $0.isInHolding && $1.isInHolding ? .orderedSame : usual($0, $1) }
        return made
    }

    var all: [Table] { [turning, unsold, sold] }

    /// The table that the keyboard is in. In the others a selection is a trace.
    var current: Table? {
        all.first {
            $0.isViewLoaded
                && ($0.table.window?.firstResponder as? NSView)?.isDescendant(of: $0.table) == true
        }
    }

    // MARK: Rows

    func show(turning rows: [Row]) {
        turningSize = fill(turning, rows)
    }

    func show(unsold rows: [Row], _ view: UnsoldView) {
        unsold.table.tableColumn(withIdentifier: .init(TaxColumn.lots.rawValue))?.title =
            (view == .holding ? TaxColumn.lots : .term).title
        unsold.table.headerView?.needsDisplay = true
        unsoldSize = fill(unsold, rows)
    }

    /// After a holding was opened or closed.
    func measure() { unsoldSize.height = unsold.fittedHeight }

    func show(sold rows: [Row], hasWashSale: Bool) {
        sold.show(column: TaxColumn.washSale.rawValue, hasWashSale)
        // Ten columns: words under a figure take less room than words beside it.
        sold.linesPerRow = rows.contains { $0.cells.values.contains { $0.detail != nil } } ? 2 : 1
        soldSize = fill(sold, rows)
    }

    /// The columns get their widths before the rows are there: a line that is made in between keeps
    /// its cells where the columns were.
    private func fill(_ table: Table, _ rows: [Row]) -> CGSize {
        let width = TaxCells.fit(table, to: rows)
        table.table.tile()
        if table.given != rows { table.setRows(rows) }
        return CGSize(width: width, height: table.fittedHeight)
    }
}

extension TaxRow where Column == TaxColumn {
    /// It is a line under a holding, which names the account.
    fileprivate var isInHolding: Bool { !isTotal && cells[.account] == nil }
}

/// The cells of the tax tables and of the sheets, and how wide they must be.
@MainActor enum TaxCells {
    typealias Row = TaxModel.Row

    static func column(
        _ column: TaxColumn, _ kind: ColumnKind = .text, sortable: Bool = false
    ) -> TableColumn<Row> {
        var made = TableColumn<Row>(
            column.rawValue, column.title, kind: kind, sortable: sortable
        ) { row in
            guard let cell = row.cells[column] else { return CellContent() }
            return CellContent(
                cell.text, secondary: cell.detail,
                color: row.isQuiet ? .secondaryLabelColor : cell.tone.textColor,
                copyText: cell.exact, help: cell.reason ?? cell.detail)
        }
        made.leastWidth = 40
        return made
    }

    /// By the exact figure, or by the words. What is not known is under every figure.
    static func order(
        _ column: TaxColumn, _ kind: ColumnKind
    ) -> (Row, Row) -> ComparisonResult {
        { a, b in
            func text(_ row: Row) -> String {
                row.cells[column].map { $0.exact ?? $0.text } ?? ""
            }
            let (a, b) = (text(a), text(b))
            guard kind == .amount else { return a.localizedStandardCompare(b) }
            return switch (Money(a)?.decimal, Money(b)?.decimal) {
            case (let a?, let b?):
                a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
            case (nil, _?): .orderedAscending
            case (_?, nil): .orderedDescending
            case (nil, nil): .orderedSame
            }
        }
    }

    /// Makes no column narrower than its figures and its heading, and answers how wide the table is
    /// then. Names may be cut: the cell's help tag and Show Details have them whole.
    static func fit(_ table: TableController<Row>, to rows: [Row]) -> CGFloat {
        var least: [String: CGFloat] = [:]
        func measure(_ rows: [Row]) {
            for row in rows {
                for (column, cell) in row.cells {
                    let words = TextWidth.figure(cell.text, bold: row.isTotal)
                    let detail = cell.detail.map(TextWidth.small) ?? 0
                    let id = column.rawValue
                    var width =
                        table.linesPerRow > 1
                        ? max(words, detail) : detail > 0 ? words + 10 + detail : words
                    if column == .holding || column == .account { width = min(width, longestName) }
                    least[id] = max(least[id] ?? 0, width)
                }
                measure(row.children ?? [])
            }
        }
        measure(rows)
        let spacing = table.table.intercellSpacing.width
        return table.table.tableColumns.reduce(0) { total, column in
            guard !column.isHidden else { return total }
            if column.identifier != .moreColumn {
                // The arrow of the column that is sorted by stands beside its heading.
                let title = TextWidth.small(column.title) + 14
                let isOutline = column === table.outline?.outlineTableColumn
                column.minWidth =
                    max(title, least[column.identifier.rawValue] ?? 0) + TextWidth.margins
                    + (isOutline ? 30 : 0)
            }
            return total + column.minWidth + spacing
        }
    }

    /// Before a name is cut.
    private static let longestName: CGFloat = 150
}

extension TaxRow {
    /// The row for VoiceOver: each cell with the name of its column.
    func spoken(_ titles: [(Column, String)]) -> String {
        titles.compactMap { column, title in
            guard let cell = cells[column], !cell.text.isEmpty else { return nil }
            let text =
                cell.text == Values.missing
                ? "not known" : cell.text.replacing("-", with: "minus ", maxReplacements: 1)
            return [title, text, cell.detail].compactMap(\.self).joined(separator: " ")
        }.joined(separator: ", ")
    }
}

/// A table on the page that is as tall as its rows, and moves sideways where the window is narrower
/// than it.
struct TaxTable: View {
    let table: TaxLists.Table
    let rows: [TaxModel.Row]
    let size: CGSize
    @State private var room: CGFloat = 0

    /// The table reaches this far past the words around it.
    private static var overhang: CGFloat { 10 }

    var body: some View {
        ScrollView(.horizontal) {
            // `TaxLists` fills it.
            GroupTable(table: table, rows: rows, show: { _ in }) {}
                .padding(.horizontal, Self.overhang)
                .frame(width: max(room, size.width), height: rows.isEmpty ? 0 : size.height)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            room = $0
        }
        .padding(.horizontal, -Self.overhang)
    }
}
