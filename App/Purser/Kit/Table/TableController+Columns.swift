import AppKit

// Columns: their order, width and visibility, and the sort, remembered under the table's name.

extension TableController {
    func makeColumns() {
        let layout = TableLayout.read(name, from: defaults)
        for id in layout?.arranged(columns.map(\.id)) ?? columns.map(\.id) {
            guard let column = columnsByID[id] else { continue }
            table.addTableColumn(systemColumn(column, layout: layout))
        }
        if let outline {
            // The triangle goes with the words that name the row.
            let first = columns.first { $0.kind == .text } ?? columns[0]
            outline.outlineTableColumn = table.tableColumn(withIdentifier: .init(first.id))
            outline.outlineTableColumn?.isHidden = false
        }
        didFitColumns = layout != nil
        if let sort = layout?.sort, columnsByID[sort.column]?.sortable == true { show(sort) }
    }

    private func systemColumn(_ column: TableColumn<Row>, layout: TableLayout?) -> NSTableColumn {
        let made = NSTableColumn(identifier: .init(column.id))
        made.title = column.kind == .mark ? "" : column.title
        if column.kind == .mark { made.headerToolTip = column.title }
        made.headerCell.alignment =
            column.kind == .amount ? .right : column.kind == .mark ? .center : .natural
        let (usual, kindsLeast): (CGFloat, CGFloat) =
            switch column.kind {
            case .text: (200, 60)
            case .date: (96, 60)
            case .amount: (110, 60)
            case .mark: (28, 24)
            case .custom: (120, 40)
            }
        let least = column.leastWidth ?? kindsLeast
        made.minWidth = least
        made.width = max(
            least, layout.flatMap { keptWidth(column.id, in: $0) } ?? column.width ?? usual)
        // Only words give and take room when the window's width changes.
        made.resizingMask =
            column.kind == .text ? [.autoresizingMask, .userResizingMask] : .userResizingMask
        let isKnown = layout?.order.contains(column.id) ?? false
        made.isHidden = isKnown ? layout!.hidden.contains(column.id) : column.hidden
        if column.sortable {
            made.sortDescriptorPrototype = NSSortDescriptor(
                key: column.id, ascending: column.sortsUpFirst)
        }
        return made
    }

    /// The narrow column of ⋯, there only when rows have a menu. A list without headings ends with
    /// its last column, as the page around it does.
    func showMoreColumn() {
        let shown = table.tableColumn(withIdentifier: .moreColumn)
        applying {
            if rowMenu == nil, let shown { table.removeTableColumn(shown) }
            guard rowMenu != nil, shown == nil, table.headerView != nil else { return }
            let more = NSTableColumn(identifier: .moreColumn)
            more.title = ""
            more.minWidth = 28
            more.maxWidth = 28
            more.width = 28
            more.resizingMask = []
            table.addTableColumn(more)
        }
    }

    func updateMoreButtons() {
        let column = table.column(withIdentifier: .moreColumn)
        guard column >= 0 else { return }
        table.enumerateAvailableRowViews { view, row in
            guard let more = view.view(atColumn: column) as? TableMoreView else { return }
            showMore(in: more, on: row == table.selectedRow)
        }
    }

    func showMore(in cell: TableMoreView, on: Bool) {
        cell.show(on, target: bridge, action: #selector(TableBridge.moreClicked))
    }

    // MARK: Remembering

    var layout: TableLayout {
        let shown = table.tableColumns.filter { $0.identifier != .moreColumn }
        return TableLayout(
            order: shown.map(\.identifier.rawValue),
            widths: Dictionary(
                uniqueKeysWithValues: shown.compactMap {
                    let id = $0.identifier.rawValue
                    // What fits its figures finds its width again.
                    return isFitting(id) ? nil : (id, $0.width)
                }),
            hidden: Set(shown.filter(\.isHidden).map(\.identifier.rawValue)), sort: sort)
    }

    func columnsChanged() {
        guard !isApplying else { return }
        layout.write(name, to: defaults)
        // The second line spans the edited columns, wherever they are now.
        if session != nil { configureVisible { path(of: $0) == session?.path } }
    }

    // MARK: Fitting figures

    private func isFitting(_ id: String) -> Bool {
        columnsByID[id]?.fit != nil && !chosenWidths.contains(id)
    }

    /// The width that a layout has for a column. One that fits its figures has it from the person:
    /// layouts once had every width, so the usual one says nothing.
    func keptWidth(_ id: String, in layout: TableLayout) -> CGFloat? {
        let width = layout.widths[id]
        guard let column = columnsByID[id], column.fit != nil else { return width }
        guard let width, width != column.width else {
            chosenWidths.remove(id)
            return nil
        }
        chosenWidths.insert(id)
        return width
    }

    func columnResized(_ id: String?) {
        if !isApplying, let id { chosenWidths.insert(id) }
        columnsChanged()
    }

    /// Makes room for the figures of rows that were read. A column never gets narrower again: the
    /// other columns would move with every page.
    func fitColumns(to rows: [Row]) {
        for column in columns {
            guard let fit = column.fit, isFitting(column.id),
                let shown = table.tableColumn(withIdentifier: .init(column.id)),
                let widest = fit.widest(rows).map({ TextWidth.figure($0, bold: false) }).max()
            else { continue }
            let needed = min(widest + TextWidth.margins, fit.most)
            guard shown.width < needed else { continue }
            let room = scrollView.contentSize.width
            let hadRoom = table.frame.width <= room
            applying {
                shown.width = needed
                table.tile()
                // The columns of words give what it takes, unless the person already scrolls to
                // the side.
                if room > 0, hadRoom, table.frame.width > room { table.sizeToFit() }
            }
            if session != nil { configureVisible { path(of: $0) == session?.path } }
        }
    }

    // MARK: Choosing

    var columnChoices: [TableColumnChoice] {
        let shown = table.tableColumns.filter { !$0.isHidden && $0.identifier != .moreColumn }
        // In the page's own order, so an item is always in the same place.
        return columns.map { column in
            let system = table.tableColumn(withIdentifier: .init(column.id))
            return TableColumnChoice(
                id: column.id, title: column.title, isShown: system?.isHidden == false,
                canHide: session == nil && system !== outline?.outlineTableColumn
                    && !(shown.count == 1 && shown.first === system),
                sortable: column.sortable && session == nil)
        }
    }

    /// Shows a column only while the page has something in it. The person's own arrangement of the
    /// others is kept.
    func show(column id: String, _ shows: Bool) {
        guard session == nil, let column = table.tableColumn(withIdentifier: .init(id)),
            column.isHidden == shows
        else { return }
        applying {
            column.isHidden = !shows
            if scrollView.contentSize.width > 0 { table.sizeToFit() }
        }
    }

    var setItems: [NSMenuItem] { session == nil ? columnSetItems() : [] }

    /// Puts these columns in this order, after what stands before the first of them. The others
    /// keep theirs.
    func arrange(columns ids: [String]) {
        let places = ids.map { table.column(withIdentifier: .init($0)) }.filter { $0 >= 0 }
        guard session == nil, places != places.sorted(), let first = places.min() else { return }
        applying {
            for (offset, id) in ids.enumerated() {
                let old = table.column(withIdentifier: .init(id))
                if old >= 0, old != first + offset {
                    table.moveColumn(old, toColumn: first + offset)
                }
            }
        }
        columnsChanged()
        // The cells that are there stay where their columns were.
        change { _ in .structure }
    }

    func toggleColumn(_ id: String) {
        guard columnChoices.first(where: { $0.id == id })?.canHide == true,
            let column = table.tableColumn(withIdentifier: .init(id))
        else { return }
        column.isHidden.toggle()
        columnsChanged()
    }

    // MARK: Sorting

    /// Sorts by a column as a click on its header does: its own direction first, then the other.
    func sort(by id: String) {
        guard let column = columnsByID[id], column.sortable else { return }
        let ascending = sort?.column == id ? !(sort?.ascending ?? true) : column.sortsUpFirst
        table.sortDescriptors = [NSSortDescriptor(key: id, ascending: ascending)]
    }

    func sortChanged() {
        guard !isApplying else { return }
        // The rows would move under the fields.
        guard session == nil else { return show(sort) }
        guard let first = table.sortDescriptors.first, let id = first.key else { return }
        let new = TableSort(column: id, ascending: first.ascending)
        guard new != sort else { return }
        sort = new
        layout.write(name, to: defaults)
        applySort(new)
    }

    /// Shows the arrow in the header without asking for anything.
    func show(_ sort: TableSort?) {
        self.sort = sort
        applying {
            table.sortDescriptors =
                sort.map { [NSSortDescriptor(key: $0.column, ascending: $0.ascending)] } ?? []
        }
    }

    func applySort(_ sort: TableSort) {
        guard let onSort else {
            // Without every row the order would be a wrong one.
            guard rows.isComplete, !given.isEmpty else { return }
            return change(keepsPlace: false) {
                $0.replaceAll(arrange(given))
                return .structure
            }
        }
        onSort(sort.column, sort.ascending)
        // The page may have answered at once.
        if !rows.isComplete { forgetRows() }
    }

    /// The rows in the chosen order when the table sorts, each group's under its heading.
    func arrange(_ rows: [Row]) -> [Row] {
        if let isTotal {
            // They stay at the foot, in the order they were given.
            let totals = rows.filter(isTotal)
            if !totals.isEmpty { return arrange(rows.filter { !isTotal($0) }) + totals }
        }
        guard onSort == nil, let sort, let column = columnsByID[sort.column] else { return rows }
        let order = column.order ?? Self.usualOrder(column)
        func sorted(_ part: [Row]) -> [Row] {
            part.enumerated().sorted { a, b in
                switch order(a.element, b.element) {
                case .orderedSame: a.offset < b.offset
                case .orderedAscending: sort.ascending
                case .orderedDescending: !sort.ascending
                }
            }.map(\.element)
        }
        guard let isGroup, rows.contains(where: isGroup) else { return sorted(rows) }
        var result: [Row] = []
        var part: [Row] = []
        for row in rows {
            if isGroup(row) {
                result += sorted(part) + [row]
                part = []
            } else {
                part.append(row)
            }
        }
        return result + sorted(part)
    }

    private static func usualOrder(
        _ column: TableColumn<Row>
    ) -> (Row, Row) -> ComparisonResult {
        { a, b in
            let (a, b) = (column.cell(a).copied, column.cell(b).copied)
            guard column.kind == .amount else { return a.localizedStandardCompare(b) }
            let posix = Locale(identifier: "en_US_POSIX")
            // What is no figure sorts under every figure.
            switch (Decimal(string: a, locale: posix), Decimal(string: b, locale: posix)) {
            case (let a?, let b?):
                return a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
            case (nil, _?): return .orderedAscending
            case (_?, nil): return .orderedDescending
            case (nil, nil): return .orderedSame
            }
        }
    }
}
