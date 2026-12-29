import AppKit
import PurserKit

// The selection, by row ID, and what goes out of the table: Copy, and rows dragged as a CSV file.

extension TableController {
    /// The selected rows, in the table's order, without group headings. After Select All in a list
    /// that is only partly read these are the rows read so far: see `everyRowExcept`.
    var selection: [Row] {
        let rows = selectedLines
        return isGroup.map { isGroup in rows.filter { !isGroup($0) } } ?? rows
    }

    /// With the headings of groups, which are selected on screen and count as nothing.
    var selectedLines: [Row] {
        let lines = table.selectedRowIndexes
        if let keptSelection, keptSelection.lines == lines { return keptSelection.rows }
        let found = selection(on: lines)
        keptSelection = (lines, found)
        selectionsFound += 1
        return found
    }

    private func selection(on lines: IndexSet) -> [Row] {
        var found =
            outline != nil && lines.count > 1 && lines.count == table.numberOfRows
            ? everyRowShown() : lines.compactMap { row(atTableRow: $0) }
        found += aside.values
        if let draft = rows.draft { found.removeAll { $0.id == draft.id } }
        return found
    }

    /// Every line of the outline, without making one for each of 50,000 rows that were never shown:
    /// a row without a line yet cannot be open.
    private func everyRowShown() -> [Row] {
        var found: [Row] = []
        found.reserveCapacity(rows.count)
        func add(_ node: Node) {
            if let row = node.row { found.append(row) }
            guard node.lines != nil, outline?.isItemExpanded(node) == true else { return }
            lines(of: node).forEach(add)
        }
        for index in 0..<rows.count {
            if let node = made[index] {
                add(node)
            } else if let row = rows[index] {
                found.append(row)
            }
        }
        return found
    }

    /// How many rows are selected, read or not.
    var selectedCount: Int {
        if let everyRowExcept { return rows.listed - everyRowExcept.count }
        if isGroup != nil { return selection.count }
        return table.selectedRowIndexes.count + aside.count
    }

    /// Selects one row, opening its parents. A row that is not read yet is selected when its page
    /// arrives.
    func select(_ id: Row.ID, scroll: Bool) {
        aside = [:]
        everyRowExcept = nil
        guard let node = node(id) else {
            awaited.selected = ["\(id)"]
            awaited.reveal = scroll ? "\(id)" : nil
            return
        }
        awaited = TableAwaited()
        var parents: [Node] = []
        while let parent = (parents.last ?? node).parent as? Node { parents.append(parent) }
        for parent in parents.reversed() { outline?.expandItem(parent) }
        guard let row = tableRow(of: node) else { return }
        applying { table.selectRowIndexes([row], byExtendingSelection: false) }
        if scroll { table.scrollRowToVisible(row) }
        noteSelection()
    }

    func row(atTableRow row: Int) -> Row? {
        // Without making a line for each of 50,000 rows after Select All.
        outline == nil ? (row < rows.count ? rows[row] : nil) : (node(atRow: row) as? Node)?.row
    }

    var selectedPlaces: IndexSet {
        outline == nil ? table.selectedRowIndexes : []
    }

    func selectionChanged() {
        guard !isApplying else { return }
        Timing.untilDrawn("Selection", sinceEvent: true)
        personChose()
        let selected = table.selectedRowIndexes
        // Extending the selection keeps the rows that are waiting for their page; a new one does not.
        if lastSelected.isEmpty || !selected.isSuperset(of: lastSelected) { aside = [:] }
        noteEveryRow(selected)
        noteSelection()
        askForRows()
    }

    /// A row that is still to come is not selected or shown any more: the person went on.
    func personChose() {
        awaited.selected = []
        awaited.everyRow = false
        awaited.reveal = nil
        personMoved()
        onChoose?()
    }

    func personMoved() { awaited.scroll = nil }

    /// Not at once: the table is being laid out.
    func roomChanged() {
        guard awaited.scroll != nil else { return }
        Task { [weak self] in
            guard let self else { return }
            goToAwaitedPlace(among: 0..<rows.count)
        }
    }

    private func noteEveryRow(_ selected: IndexSet) {
        let count = table.numberOfRows
        guard !rows.isComplete, selected.count > 0 else {
            everyRowExcept = nil
            return
        }
        if selected.count == count {
            everyRowExcept = []
            return
        }
        guard everyRowExcept != nil else { return }
        let left = IndexSet(integersIn: 0..<count).subtracting(selected)
        let ids = left.compactMap { row(atTableRow: $0)?.id }
        let namesEach = selected.allSatisfy { row(atTableRow: $0) != nil }
        everyRowExcept = ids.count == left.count && !namesEach ? Set(ids) : nil
    }

    private func noteSelection() {
        lastSelected = table.selectedRowIndexes
        updateMoreButtons()
        refreshStatus()
        onSelect?(selection)
    }

    // MARK: Keeping it

    func selectedPaths() -> [[Row.ID]: Row] {
        guard everyRowExcept == nil else { return [:] }
        var found = aside
        for line in table.selectedRowIndexes {
            if outline == nil {
                if let row = rows[line] { found[[row.id]] = row }
            } else if let node = node(atRow: line) as? Node, let path = path(of: node) {
                found[path] = node.row
            }
        }
        return found
    }

    func restoreSelection(_ selected: [[Row.ID]: Row]) {
        let before = Set(selected.keys)
        aside = [:]
        var lines = IndexSet()
        if let everyRowExcept {
            lines = IndexSet(integersIn: 0..<table.numberOfRows)
            for id in everyRowExcept {
                if let row = node(at: [id]).flatMap(tableRow) { lines.remove(row) }
            }
        }
        for (path, row) in selected {
            if let node = node(at: path) {
                if let line = tableRow(of: node) { lines.insert(line) }
            } else if !rows.isComplete {
                aside[path] = row
            }
        }
        table.selectRowIndexes(lines, byExtendingSelection: false)
        lastSelected = table.selectedRowIndexes
        updateMoreButtons()
        if rows.isComplete, before.contains(where: { node(at: $0) == nil }) { onSelect?(selection) }
    }

    /// Selects the rows among the new ones that were waiting for their page.
    func arrived(_ range: Range<Int>) {
        var lines = IndexSet()
        for path in aside.keys {
            if let node = node(at: path), let line = tableRow(of: node) {
                aside[path] = nil
                lines.insert(line)
            }
        }
        let isAwaited = !awaited.isEmpty
        if awaited.everyRow, rows.count > 0 {
            awaited.everyRow = false
            everyRowExcept = rows.isComplete ? nil : []
            lines = IndexSet(integersIn: 0..<table.numberOfRows)
        }
        if isAwaited { lines.formUnion(awaitedLines(in: range)) }
        guard !lines.isEmpty else { return }
        table.selectRowIndexes(lines, byExtendingSelection: true)
        lastSelected = table.selectedRowIndexes
        updateMoreButtons()
        if isAwaited { onSelect?(selection) }
    }

    /// Opens and scrolls to the rows in `range` that were waited for; the lines to select.
    private func awaitedLines(in range: Range<Int>) -> IndexSet {
        var found: [Int] = []
        var lines = IndexSet()
        for index in range {
            guard let id = rows[index]?.id else { continue }
            let key = "\(id)"
            if awaited.open.remove(key) != nil {
                openPaths.insert([id])
                outline?.expandItem(topLine(index))
            }
            if awaited.selected.remove(key) != nil { found.append(index) }
            lines.formUnion(awaitedLines(under: [id]))
            if awaited.reveal == key, let line = tableRow(of: topLine(index)) {
                awaited.reveal = nil
                table.scrollRowToVisible(line)
            }
        }
        goToAwaitedPlace(among: range)
        return lines.union(IndexSet(found.compactMap { tableRow(of: topLine($0)) }))
    }

    /// Tried again when more rows are there or the window has another size, until the list is long
    /// enough to be there. Whatever the person does ends it.
    func goToAwaitedPlace(among range: Range<Int>) {
        guard let wanted = awaited.scroll, rows.count > 0 else { return }
        // To its place first, so that the right page is asked for; then to the row itself. A
        // list that is shorter now ends before that place.
        let place = min(wanted.place, rows.count - 1)
        let index = range.first { rows[$0].map { "\($0.id)" == wanted.id } ?? false }
        guard let line = tableRow(of: topLine(index ?? place)) else { return }
        let y = table.rect(ofRow: line).minY - wanted.offset
        scroll(toY: y)
        let isThere = scrollView.contentView.bounds.minY >= y - 1
        if isThere, index != nil || rows[place] != nil { awaited.scroll = nil }
    }

    /// The lines to select under an open row.
    private func awaitedLines(under path: [Row.ID]) -> IndexSet {
        guard !awaited.selected.isEmpty, openPaths.contains(path), let node = node(at: path)
        else { return [] }
        var found = IndexSet()
        for line in lines(of: node) {
            guard let id = line.row?.id else { continue }
            if awaited.selected.contains("\(id)"), let row = tableRow(of: line) {
                awaited.selected.remove("\(id)")
                found.insert(row)
            }
            found.formUnion(awaitedLines(under: path + [id]))
        }
        return found
    }

    // MARK: Copy and drag

    /// Off while a selected row is not read yet: a part of what was selected would pass for all.
    var canCopy: Bool {
        everyRowExcept == nil && aside.isEmpty && !table.selectedRowIndexes.isEmpty
            && unreadPlaces.isEmpty && !selection.isEmpty
    }

    /// The selected rows as Copy puts them on the clipboard.
    var copiedText: String? {
        canCopy ? TableText.tabSeparated(cells(of: selection)) : nil
    }

    func copyRows() {
        guard let text = copiedText else { return NSSound.beep() }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        board.setString(text, forType: .tabularText)
    }

    func cells(of rows: [Row]) -> [[TableText.Cell]] {
        let columns = table.tableColumns.filter { !$0.isHidden }.compactMap {
            columnsByID[$0.identifier.rawValue]
        }
        return rows.map { row in
            columns.map { .init(text: $0.cell(row).copied, isAmount: $0.kind == .amount) }
        }
    }

    /// The whole selection is one file, so the first row carries it. The others only show that they
    /// come along, and the system counts them beside the pointer.
    func dragWriter(forRow line: Int) -> (any NSPasteboardWriting)? {
        guard session == nil else { return nil }
        let row = row(atTableRow: line)
        if let row, isGroup?(row) == true { return nil }
        guard table.selectedRowIndexes.contains(line) else {
            return row.flatMap { drag(.read([$0])) }
        }
        let drag = draggedRows ?? findDraggedRows()
        guard let taken = drag.taken else { return nil }
        guard line != drag.carrier else { return self.drag(taken) }
        guard table.selectedRowIndexes.count <= TableDragLabel.rows else { return nil }
        let companion = NSPasteboardItem()
        companion.setString("", forType: TableDrag.companion)
        return companion
    }

    /// Says how many rows there are where they do not go along one by one.
    func dragBegan(_ session: NSDraggingSession, at point: NSPoint, rows: Int) {
        guard rows == 1, table.selectedRowIndexes.count > TableDragLabel.rows else { return }
        let count = selectedCount
        TableDragLabel.show("\(count.formatted()) \(rowWords.many)", on: session, at: point)
    }

    /// Kept for the drag that is starting, because the system asks once for each selected row.
    private func findDraggedRows() -> DraggedRows<Row> {
        let first = table.selectedRowIndexes.first { line in
            guard let isGroup, let row = row(atTableRow: line) else { return true }
            return !isGroup(row)
        }
        let taken = taken.flatMap { offer($0) == nil ? nil : $0 }
        let drag = DraggedRows(carrier: first ?? -1, taken: taken)
        draggedRows = drag
        Task { [weak self] in self?.draggedRows = nil }
        return drag
    }

    private func drag(_ taken: TakenRows<Row>) -> TableDrag? {
        guard let offer = offer(taken) else { return nil }
        var text: String?
        if case .read(let rows) = taken { text = TableText.tabSeparated(cells(of: rows)) }
        return TableDrag(offer, text: text) { [weak table] error in
            guard !(error is CancellationError), let window = table?.window else { return }
            Alerts.show(error, title: "Could not write \(offer.fileName).", in: window)
        }
    }
}

/// What a drag that is starting takes along. Nil when it cannot be dragged.
struct DraggedRows<Row: Identifiable & Sendable> {
    /// The line that carries the file.
    let carrier: Int
    let taken: TakenRows<Row>?
}
