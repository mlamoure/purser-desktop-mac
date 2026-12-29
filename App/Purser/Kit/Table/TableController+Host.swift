import AppKit
import PurserKit

// What the system views ask of the table and tell it.

extension TableController: TableHost {
    // MARK: Lines

    func lineCount(under parent: TableNode?) -> Int {
        guard let parent = parent as? Node else { return made.count }
        return lines(of: parent).count
    }

    func line(_ index: Int, under parent: TableNode?) -> TableNode {
        guard let parent = parent as? Node else { return topLine(index) }
        return lines(of: parent)[index]
    }

    func canOpen(_ node: TableNode) -> Bool {
        guard let row = (node as? Node)?.row else { return false }
        return childRows?(row)?.isEmpty == false
    }

    var hasGroups: Bool { isGroup != nil }

    /// A heading that opens can be walked to, so that → and ← reach it.
    func canSelect(_ node: TableNode) -> Bool {
        guard let isGroup, let row = (node as? Node)?.row, isGroup(row) else { return true }
        return canOpen(node)
    }

    func height(of node: TableNode) -> CGFloat {
        guard let session, let node = node as? Node, path(of: node) == session.path else {
            return lineHeight
        }
        return lineHeight + session.extraHeight
    }

    func node(atRow row: Int) -> TableNode? {
        guard row >= 0 else { return nil }
        if let outline { return outline.item(atRow: row) as? TableNode }
        return row < made.count ? topLine(row) : nil
    }

    // MARK: Views

    func rowView(for node: TableNode) -> TableRowView {
        // Rows that open are recycled among themselves: the outline would otherwise add its triangle
        // to a view and take it away again as one row after another scrolls past.
        let identifier =
            outline != nil && canOpen(node) ? TableRowView.opening : TableRowView.identifier
        let view =
            table.makeView(withIdentifier: identifier, owner: nil) as? TableRowView
            ?? TableRowView()
        view.identifier = identifier
        if let node = node as? Node { configure(view, for: node) }
        return view
    }

    func configure(_ view: TableRowView, for node: Node) {
        let row = node.row
        // Not the system's group style: with the second column hidden it draws the first cell of a
        // heading across all the others.
        view.below = session.flatMap { path(of: node) == $0.path ? $0.below : nil }
        applyGlow(to: view, id: row?.id)
    }

    func cellView(for node: TableNode, column: NSTableColumn) -> NSView? {
        guard let node = node as? Node else { return nil }
        let isMore = column.identifier == .moreColumn
        let reused = table.makeView(withIdentifier: column.identifier, owner: nil)
        let cell = reused ?? (isMore ? TableMoreView() : TableCellView())
        cell.identifier = column.identifier
        fill(cell, column: column, node: node)
        return cell
    }

    func fill(_ cell: NSView, column: NSTableColumn, node: Node) {
        if let more = cell as? TableMoreView {
            more.lineHeight = lineHeight
            more.onPress =
                node.row == nil
                ? nil : { [weak self, weak more] in more.map { self?.showMore(from: $0) } }
            showMore(in: more, on: node.row != nil && isFirstSelected(node))
            return
        }
        guard let cell = cell as? TableCellView,
            let column = columnsByID[column.identifier.rawValue]
        else { return }
        let isClickable = column.onClick != nil && node.row != nil
        cell.show(
            node.row.map(column.cell), kind: column.kind,
            isBold: node.row.map { isGroup?($0) == true || isTotal?($0) == true } ?? false,
            lines: linesPerRow, lineHeight: lineHeight,
            signTarget: isClickable ? (bridge, #selector(TableBridge.signClicked)) : nil)
        let edited = session.flatMap { path(of: node) == $0.path ? $0 : nil }
        cell.edit(with: edited?.editors.cells[column.id])
        // AppKit gives VoiceOver its own stand-ins for the rows, which know only the cells: what is
        // to be read for a row has to be said by one of them.
        cell.sentence =
            column.id != namingColumn
            ? nil
            : { [spoken] in node.row.map { spoken?($0) ?? column.cell($0).text } ?? "Loading" }
        cell.host = self
        cell.below = edited.flatMap { column.id == firstEdited($0) ? $0.below : nil }
    }

    /// The column whose cell speaks for the row: the one with the row's own words.
    private var namingColumn: String? {
        if let outline { return outline.outlineTableColumn?.identifier.rawValue }
        // Asked for every cell of a scroll, so without making lists.
        let columns = table.tableColumns
        let isText = { [columnsByID] (column: NSTableColumn) in
            !column.isHidden && columnsByID[column.identifier.rawValue]?.kind == .text
        }
        return (columns.first(where: isText) ?? columns.first { !$0.isHidden })?.identifier.rawValue
    }

    private func isFirstSelected(_ node: Node) -> Bool {
        let selected = table.selectedRow
        return selected >= 0 && self.node(atRow: selected) === node
    }

    private func firstEdited(_ session: EditSession<Row>) -> String? {
        table.tableColumns.first {
            !$0.isHidden && session.editors.cells[$0.identifier.rawValue] != nil
        }?.identifier.rawValue
    }

    // MARK: Pointer

    func doubleClick(row: Int, column: Int) {
        guard session == nil, let node = node(atRow: row) as? Node, let found = node.row else {
            return
        }
        if isGroup?(found) == true {
            guard let outline else { return }
            outline.isItemExpanded(node) ? outline.collapseItem(node) : outline.expandItem(node)
            return
        }
        let id = column < 0 ? nil : table.tableColumns[column].identifier.rawValue
        editOrOpen(found, at: id)
    }

    private func editOrOpen(_ row: Row, at column: String?) {
        if editors?(row) != nil {
            beginEditing(row.id, at: column)
        } else if let onOpen {
            onOpen(row)
        } else {
            NSSound.beep()
        }
    }

    func click(onSignIn view: NSView) {
        let column = table.column(for: view)
        guard column >= 0, let row = (node(atRow: table.row(for: view)) as? Node)?.row else {
            return
        }
        columnsByID[table.tableColumns[column].identifier.rawValue]?.onClick?(row)
    }

    func menu(forRow row: Int) -> NSMenu? {
        guard let clicked = (node(atRow: row) as? Node)?.row else { return nil }
        let isHeading = isGroup?(clicked) ?? false
        let isSelected = table.selectedRowIndexes.contains(row) && !isHeading
        let menu = rowMenu?(isSelected ? selection : [clicked])
        if let menu, !isHeading,
            let share = (isSelected ? taken : .read([clicked])).flatMap({ shareItem($0, row: row) })
        {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addItem(share)
        }
        return menu
    }

    func showMore(from button: NSView) {
        guard let menu = menu(forRow: table.row(for: button)) else { return }
        menu.popUp(
            positioning: nil, at: NSPoint(x: 0, y: button.isFlipped ? button.bounds.maxY : 0),
            in: button)
    }

    // MARK: Keyboard

    /// Return, Space, Escape and, in an edited row, Tab. Everything else is the system's.
    func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.specialKey
        let isReturn = key == .carriageReturn || key == .enter
        // The system makes a command of Escape in a field, but not in the table itself.
        if modifiers.isEmpty, event.charactersIgnoringModifiers == "\u{1B}" { return cancel() }
        if let session {
            if key == .tab || key == .backTab {
                moveInEditor(backwards: key == .backTab || modifiers == .shift)
                return true
            }
            if modifiers.isEmpty, isReturn {
                saveEdit()
                return true
            }
            // A button leaves Space to what it stands in, and here that is the table.
            if modifiers.isEmpty, event.charactersIgnoringModifiers == " ",
                let button = table.window?.firstResponder as? NSButton, owns(session, button)
            {
                button.performClick(nil)
                return true
            }
            // A key that a field has no use for, such as a letter in a date, comes on to the table.
            // There it would jump to another row and take the keyboard from the field.
            guard modifiers.isSubset(of: .shift), ownsKeyboard(session) else { return false }
            NSSound.beep()
            return true
        }
        // As with a double-click, the page sees that Command is held: a new tab.
        if isReturn, modifiers == .command, let row = onlySelected, let onOpen,
            editors?(row) == nil
        {
            onOpen(row)
            return true
        }
        guard modifiers.isEmpty else { return false }
        if isReturn {
            // The second press of a double Return, after the first one saved: it opens nothing.
            let sinceSave = ProcessInfo.processInfo.systemUptime - lastSave
            if sinceSave < NSEvent.doubleClickInterval { return true }
            // With nothing to open, Return is the default button's: that of the sheet the table is
            // in. Without one the system beeps.
            if table.selectedRowIndexes.isEmpty {
                return table.window?.performKeyEquivalent(with: event) == true
            }
            guard let row = onlySelected else {
                NSSound.beep()
                return true
            }
            editOrOpen(row, at: nil)
            return true
        }
        // A space inside the words being typed belongs to them.
        if event.charactersIgnoringModifiers == " ", !isTyping, onPreview != nil {
            if let preview, preview.isShown {
                preview.close()
            } else if let row = onlySelected {
                onPreview?(row)
            } else {
                NSSound.beep()
            }
            return true
        }
        return false
    }

    private var onlySelected: Row? {
        table.selectedRowIndexes.count == 1 && aside.isEmpty ? selection.first : nil
    }

    func cancel() -> Bool {
        if session != nil {
            cancelEdit()
            return true
        }
        guard let preview, preview.isShown else { return false }
        preview.close()
        return true
    }

    func typeSelectText(_ node: TableNode) -> String? {
        (node as? Node)?.row.flatMap { typeSelect?($0) }
    }

    func typed() { lastTyped = .now }

    private var isTyping: Bool {
        lastTyped.map { ContinuousClock.now - $0 < .seconds(1) } ?? false
    }

    func opened(_ node: TableNode, _ isOpen: Bool) {
        // Other rows are on the lines below it now.
        keptSelection = nil
        guard !isApplying, let path = (node as? Node).flatMap(path) else { return }
        Timing.untilDrawn("Open", sinceEvent: true)
        if isOpen {
            openPaths.insert(path)
        } else {
            openPaths.remove(path)
        }
        lastSelected = table.selectedRowIndexes
        askForRows()
    }
}
