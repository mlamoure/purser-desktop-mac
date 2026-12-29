import AppKit

/// What a window remembers of a table: IDs and the arrangement, never what a row says.
private struct TableState: Codable {
    var layout: TableLayout
    var selected: [String]
    var open: [String]
    /// The first row on screen, its place among the top-level rows, and how far it is cut off.
    var first: String?
    var place = 0
    var offset: CGFloat = 0
    /// The whole list was selected, part of which was not read. Optional, as anything added later
    /// must be: a state that an earlier version wrote has none.
    var everyRow: Bool?
}

extension TableController {
    /// The columns, sort, selection, open rows and place on screen, for the window to restore. What
    /// was restored and is still to come is saved again: a window can close before its rows are read.
    func saveState() -> Data {
        // Without its exceptions the whole list is another selection, so those are not saved.
        let isWhole = everyRowExcept != nil
        let chosen = isWhole ? [] : selectedLines.map { "\($0.id)" }
        var state = TableState(
            layout: layout,
            selected: awaited.selected.union(chosen).sorted(),
            open: awaited.open.union(openPaths.compactMap { $0.count == 1 ? "\($0[0])" : nil })
                .sorted())
        if awaited.everyRow || everyRowExcept?.isEmpty == true { state.everyRow = true }
        if let scroll = awaited.scroll {
            (state.first, state.place, state.offset) = scroll
        } else if let line = scrollAnchor().lines.first, let id = line.path.first,
            let node = node(at: [id]), let row = tableRow(of: node)
        {
            // From its top-level row, also when a line far under that one is the first on screen.
            state.first = "\(id)"
            state.place = node.index - rows.lines.lowerBound
            state.offset = table.rect(ofRow: row).minY - scrollView.contentView.bounds.minY
        }
        return (try? JSONEncoder().encode(state)) ?? Data()
    }

    /// Brings `saveState` back. Rows that are not read yet are selected and opened when they
    /// arrive. A page that sorts reads `sort` before it asks for its first rows.
    func restoreState(_ data: Data) {
        guard let state = try? JSONDecoder().decode(TableState.self, from: data) else { return }
        restore(state.layout)
        awaited.selected = Set(state.selected)
        awaited.open = Set(state.open)
        awaited.everyRow = state.everyRow ?? false
        awaited.scroll = state.first.map { ($0, state.place, state.offset) }
        applying { arrived(0..<rows.count) }
        refreshStatus()
        askForRows()
    }

    private func restore(_ layout: TableLayout) {
        applying {
            for (index, id) in layout.arranged(columns.map(\.id)).enumerated() {
                let from = table.column(withIdentifier: .init(id))
                if from != index { table.moveColumn(from, toColumn: index) }
                guard layout.order.contains(id) else { continue }
                let column = table.tableColumns[index]
                column.width = keptWidth(id, in: layout) ?? column.width
                column.isHidden =
                    layout.hidden.contains(id) && column !== outline?.outlineTableColumn
            }
        }
        didFitColumns = true
        let sort = layout.sort.flatMap { columnsByID[$0.column]?.sortable == true ? $0 : nil }
        let isNew = sort != self.sort
        show(sort)
        guard isNew, let sort, rows.count > 0 else { return }
        applySort(sort)
    }
}
