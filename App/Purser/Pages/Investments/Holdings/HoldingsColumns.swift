import AppKit
import PurserKit

/// The columns of the holdings: the name, then every figure there is. Which of them show is the
/// person's choice, by the header, by View › Columns or as a set.
@MainActor enum HoldingsColumns {
    static let name = "name"

    /// `isAscending` is how the table is sorted while it asks, and `change` what a row was before a
    /// change of a moment ago.
    static func make(
        change: @escaping (HoldingsRow) -> String?, isAscending: @escaping () -> Bool
    ) -> [TableColumn<HoldingsRow>] {
        var name = TableColumn<HoldingsRow>(name, "Holding", sortable: true) { row in
            let change = change(row)
            // First what changed: the end is what a narrow column cuts.
            let words = [change, row.words].compactMap(\.self)
            let help = [change, help(row)].compactMap(\.self)
            return CellContent(
                row.name, secondary: words.isEmpty ? nil : words.joined(separator: " · "),
                color: row.kind == .note || row.kind == .unvested ? .secondaryLabelColor : nil,
                help: help.isEmpty ? nil : help.joined(separator: "\n"))
        }
        name.width = 280
        name.leastWidth = 110
        name.order = { a, b in
            last(a, b, isAscending()) ?? a.name.localizedStandardCompare(b.name)
        }
        return [name] + order.map { figure($0, isAscending) }
    }

    /// The cost stands before the value, as in the Tax set.
    static let order: [HoldingColumn] = {
        var all = HoldingColumn.allCases
        all.removeAll { $0 == .costBasis }
        all.insert(.costBasis, at: all.firstIndex(of: .value)!)
        return all
    }()

    private static func figure(
        _ column: HoldingColumn, _ isAscending: @escaping () -> Bool
    ) -> TableColumn<HoldingsRow> {
        var made = TableColumn<HoldingsRow>(
            column.rawValue, column.title, kind: .amount, sortable: true,
            hidden: !HoldingColumnSet.simple.columns.contains(column)
        ) { row in
            guard let cell = row.cells[column] else { return CellContent() }
            return CellContent(
                cell.text, secondary: cell.detail, color: cell.tone.textColor,
                copyText: cell.exact, help: cell.reason)
        }
        (made.width, made.leastWidth) = (usual(column), 40)
        made.order = { a, b in
            if let last = last(a, b, isAscending()) { return last }
            // What is not known is under every figure. A date is written so that it sorts.
            let (a, b) = (a.cells[column]?.exact ?? "", b.cells[column]?.exact ?? "")
            guard column != .priceDate else { return a.compare(b) }
            return switch (Money(a)?.decimal, Money(b)?.decimal) {
            case (let a?, let b?):
                a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
            case (nil, _?): .orderedAscending
            case (_?, nil): .orderedDescending
            case (nil, nil): .orderedSame
            }
        }
        return made
    }

    /// Gives every figure its room. Where the window is too narrow for the usual widths, a column is
    /// as wide as its longest figure, first with the percentage beside it and then without; the
    /// names take what is left.
    static func fit(_ table: TableController<HoldingsRow>, to rows: [HoldingsRow]) {
        let room = table.visibleWidth
        guard room > 0 else { return }
        var least: [HoldingColumn: (bare: CGFloat, full: CGFloat)] = [:]
        func measure(_ rows: [HoldingsRow]) {
            for row in rows {
                let isBold = row.isHeading || row.kind == .total
                for (column, cell) in row.cells {
                    let words = TextWidth.figure(cell.text, bold: isBold)
                    let detail = cell.detail.map { TextWidth.small($0) + 10 } ?? 0
                    let old = least[column] ?? (0, 0)
                    least[column] = (max(old.bare, words), max(old.full, words + detail))
                }
                measure(row.children ?? [])
            }
        }
        measure(rows)
        let shown = table.table.tableColumns.filter { !$0.isHidden }
        let figures = shown.compactMap { column in
            HoldingColumn(rawValue: column.identifier.rawValue).map { id in
                let title = TextWidth.small(column.title) + 8
                let (bare, full) = least[id] ?? (0, 0)
                return (
                    column, usual(id), max(bare, title) + TextWidth.margins,
                    max(full, title) + TextWidth.margins
                )
            }
        }
        let more = shown.first { $0.identifier == .moreColumn }?.width ?? 0
        let spacing = table.table.intercellSpacing.width * CGFloat(shown.count)
        let left = room - more - spacing - 170
        let isWide = figures.reduce(0) { $0 + max($1.1, $1.3) } <= left
        let isFull = figures.reduce(0) { $0 + $1.3 } <= left
        table.applying {
            for (column, usual, bare, full) in figures {
                column.minWidth = bare
                column.width = isWide ? max(usual, full) : isFull ? full : bare
            }
            let used = figures.reduce(more + spacing) { $0 + $1.0.width }
            guard let name = table.table.tableColumn(withIdentifier: .init(Self.name)) else {
                return
            }
            name.width = max(name.minWidth, room - used)
            // What the table adds at its ends.
            table.table.tile()
            name.width = max(name.minWidth, name.width - (table.table.frame.width - room))
            // Not at once after columns have moved, without this.
            table.table.tile()
        }
    }

    private static func usual(_ column: HoldingColumn) -> CGFloat {
        switch column {
        case .totalGain: 150
        case .periodGain, .shortTerm, .longTerm, .value, .costBasis, .added, .paidOut: 110
        case .priceDate, .yourReturn, .versusBenchmark: 100
        case .shares, .price, .gainPercent: 84
        case .weight, .lots: 68
        }
    }

    /// Cash, and the shares of no lot, stay under the holdings in either direction. Lots keep their
    /// order, the oldest first.
    private static func last(_ a: HoldingsRow, _ b: HoldingsRow, _ isAscending: Bool)
        -> ComparisonResult?
    {
        if case .lot = a.kind, case .lot = b.kind { return .orderedSame }
        guard a.staysLast || b.staysLast else { return nil }
        guard a.staysLast != b.staysLast else { return .orderedSame }
        return a.staysLast == isAscending ? .orderedDescending : .orderedAscending
    }

    /// What its words mean, for who points at them. Space shows the same.
    private static func help(_ row: HoldingsRow) -> String? {
        let parts = [row.detail].compactMap(\.self) + row.flags.map { "\($0.words): \($0.meaning)" }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }
}

extension ChartTone {
    /// The colour of a figure in a table. Nil for the usual one.
    var textColor: NSColor? {
        switch self {
        case .positive: .readableGreen
        case .negative: .readableRed
        case .warning: .readableOrange
        case .secondary: .secondaryLabelColor
        case .plain, .accent, .faint, .second, .benchmark, .otherBenchmark, .assetClass: nil
        }
    }
}
