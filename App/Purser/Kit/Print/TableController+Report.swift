import AppKit
import PurserKit

// A table's rows as a report's lines, made from the same columns that draw them on screen.

extension TableController {
    /// The columns the person shows, in their order.
    private var printed: [(column: TableColumn<Row>, title: String)] {
        table.tableColumns.filter { !$0.isHidden }.compactMap { shown in
            guard let column = columnsByID[shown.identifier.rawValue], column.isPrinted else {
                return nil
            }
            // A page may put more into a heading than its column has: "vs VOO".
            return (column, column.kind == .mark ? column.title : shown.title)
        }
    }

    var reportColumns: [ReportColumn] {
        printed.map { column, title in
            let kind: ReportColumn.Kind =
                switch column.kind {
                case .amount: .figure
                case .date, .mark: .short
                case .text, .custom: .words
                }
            return ReportColumn(id: column.id, title: title, kind: kind)
        }
    }

    /// Every line as the outline stands: what is under a closed row is not among them. A page whose
    /// table is not on screen gives the `rows`.
    ///
    /// `kind` says what a line is, and is told whether the lines under it are among them. `parts` are
    /// what a file has beside a column, by its id. `adjust` has the last word on a cell: a sign has
    /// no text, and a moment no form for a file.
    func reportTable(
        title: String? = nil, rows given: [Row]? = nil, closing: [String] = [],
        skips: (Row) -> Bool = { _ in false }, currency: (Row) -> String? = { _ in nil },
        kind: (_ row: Row, _ isOpen: Bool) -> String? = { _, _ in nil },
        parts: [String: [ReportColumn.Part]] = [:],
        adjust: (_ column: String, Row, inout ReportCell) -> Void = { _, _, _ in }
    ) -> ReportTable {
        let columns = printed.map(\.column)
        let selected = table.selectedRowIndexes
        let opened = openRowIDs
        func line(_ row: Row, depth: Int, isSelected: Bool) -> ReportLine {
            let cells = columns.map { column in
                let content = column.cell(row)
                var cell = ReportCell(
                    text: content.text, secondary: content.secondary,
                    ink: ReportInk(content.color), isStruck: content.isStruck,
                    copied: content.copyText)
                adjust(column.id, row, &cell)
                return cell
            }
            return ReportLine(
                cells: cells, depth: depth,
                style: isTotal?(row) == true ? .total : isGroup?(row) == true ? .heading : .row,
                isSelected: isSelected, currency: currency(row),
                row: kind(row, opened.contains(row.id)))
        }
        let lines: [ReportLine]
        if let given {
            let ids = Set(selection.map(\.id))
            lines = given.filter { !skips($0) }
                .map { line($0, depth: 0, isSelected: ids.contains($0.id)) }
        } else {
            lines = (0..<table.numberOfRows).compactMap { place in
                guard let row = row(atTableRow: place), row.id != self.rows.draft?.id, !skips(row)
                else { return nil }
                return line(
                    row, depth: outline?.level(forRow: place) ?? 0,
                    isSelected: selected.contains(place))
            }
        }
        let shown = reportColumns.map { column in
            var column = column
            column.parts = parts[column.id] ?? []
            return column
        }
        return ReportTable(title: title, columns: shown, lines: lines, closing: closing)
    }

    /// The rows whose lines stand under them now.
    private var openRowIDs: Set<Row.ID> {
        guard let outline else { return [] }
        return Set(
            (0..<outline.numberOfRows).compactMap { place in
                guard let item = outline.item(atRow: place), outline.isItemExpanded(item) else {
                    return nil
                }
                return row(atTableRow: place)?.id
            })
    }
}

extension ReportColumn.Part {
    /// Whether a rate is of a year or of the whole period, after the column of the rate.
    static func period(of title: String) -> Self { .init(id: "period", title: "\(title), period") }
}

extension ReportCell {
    /// A rate's own words are "8.1% a year"; its figure is the number alone.
    mutating func setPeriod(of cell: HoldingCell?) { parts["period"] = cell?.basis }
}
