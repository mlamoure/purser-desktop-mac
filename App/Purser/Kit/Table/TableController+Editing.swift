import AppKit

/// One row being edited in place: the page's fields, and what stands under them.
@MainActor
final class EditSession<Row: Identifiable> {
    let path: [Row.ID]
    let editors: RowEditors
    var isSaving = false
    /// The second line and the reason a save failed, under the cells.
    let below = NSView()
    let problem = RowNote(labelWithString: "")

    /// The least the second line gets, so that one field has room around it.
    static var secondLineHeight: CGFloat { 28 }
    var secondHeight: CGFloat {
        guard let second = editors.secondLine else { return 0 }
        return max(Self.secondLineHeight, second.fittingSize.height + 6)
    }
    static var problemHeight: CGFloat { 20 }

    init(path: [Row.ID], editors: RowEditors) {
        self.path = path
        self.editors = editors
        problem.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        problem.color = .readableRed
        problem.lineBreakMode = .byTruncatingTail
        problem.allowsExpansionToolTips = true
        problem.isHidden = true
        problem.setAccessibilityIdentifier("table.problem")
        below.addSubview(problem)
        if let second = editors.secondLine { below.addSubview(second) }
    }

    var extraHeight: CGFloat {
        secondHeight + (problem.isHidden ? 0 : Self.problemHeight)
    }

    var views: [NSView] { Array(editors.cells.values) + [editors.secondLine].compactMap(\.self) }
}

extension TableController {
    var isEditing: Bool { session != nil }

    /// Turns the row's cells into the page's fields, the keyboard in the first one. While another
    /// row is open the keyboard goes back to it instead: only Return and Escape end an edit.
    func beginEditing(_ id: Row.ID) { beginEditing(id, at: nil) }

    func beginEditing(_ id: Row.ID, at column: String?) {
        guard session == nil else { return focusEditor(at: nil) }
        guard let node = node(id), let path = path(of: node), let row = node.row,
            let editors = editors?(row)
        else { return }
        if tableRow(of: node) == nil { select(id, scroll: true) }
        guard let line = tableRow(of: node) else { return }
        preview?.close()
        personChose()
        session = EditSession(path: path, editors: editors)
        NotificationCenter.default.addObserver(
            bridge, selector: #selector(TableBridge.fieldEnded),
            name: NSControl.textDidEndEditingNotification, object: nil)
        showEditing(node)
        table.scrollRowToVisible(line)
        focusEditor(at: column)
    }

    /// Opens a new row above all others, the keyboard in `column`. It is there for as long as it is
    /// typed: saving takes it away, and the list then brings the row it became. While another row is
    /// open the keyboard goes back to that one.
    func beginDraft(_ row: Row, at column: String?) {
        guard session == nil else { return focusEditor(at: nil) }
        guard editors?(row) != nil else { return }
        change(keepsPlace: false) {
            $0.draft = row
            return .structure
        }
        beginEditing(row.id, at: column)
    }

    /// The second line is higher or lower than it was, or has other fields.
    func editorResized() {
        guard let session, let node = node(at: session.path) else { return }
        showEditing(node)
        linkFields()
        if let row = tableRow(of: node) { table.scrollRowToVisible(row) }
    }

    /// Saves what the fields hold, as Return does. A second call while it saves does nothing.
    func saveEdit() {
        guard let session, !session.isSaving else { return }
        session.isSaving = true
        Task { [weak self] in
            do {
                try await session.editors.save()
                self?.lastSave = ProcessInfo.processInfo.systemUptime
                self?.endEditing(session)
            } catch {
                session.isSaving = false
                if !(error is CancellationError) { self?.show(problem: error, in: session) }
            }
        }
    }

    /// Puts the row back as it was, as Escape does. A save that was sent runs to its end.
    func cancelEdit() {
        if let session, !session.isSaving { endEditing(session) }
    }

    private func endEditing(_ ended: EditSession<Row>) {
        guard session === ended else { return }
        // Before the fields go, or the window would have no first responder.
        if ownsKeyboard(ended) { view.window?.makeFirstResponder(table) }
        session = nil
        NotificationCenter.default.removeObserver(
            bridge, name: NSControl.textDidEndEditingNotification, object: nil)
        if let node = node(at: ended.path) {
            showEditing(node)
        } else {
            ended.below.removeFromSuperview()
        }
        if rows.draft != nil {
            var list = heldRows ?? rows
            list.draft = nil
            heldRows = list
        }
        applyHeld()
        askForRows()
    }

    private func applyHeld() {
        let changed = heldValues
        heldValues = []
        if let held = heldRows {
            heldRows = nil
            change {
                $0 = held
                return .structure
            }
        } else {
            for index in changed { applyValues(index..<(index + 1)) }
        }
    }

    private func show(problem error: any Error, in session: EditSession<Row>) {
        guard self.session === session else { return }
        let words = errorWords(error)
        session.problem.stringValue = words
        session.problem.isHidden = false
        if let node = node(at: session.path) {
            showEditing(node)
            // The words are under the fields, and the row may be the last one in sight.
            if let row = tableRow(of: node) { table.scrollRowToVisible(row) }
        }
        NSAccessibility.post(
            element: view.window ?? table as Any, notification: .announcementRequested,
            userInfo: [
                .announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
    }

    /// Fills the row again and gives it the height its fields need.
    private func showEditing(_ node: Node) {
        configureVisible { $0 === node }
        guard let row = tableRow(of: node) else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            table.noteHeightOfRows(withIndexesChanged: [row])
        }
    }

    // MARK: Keyboard

    func ownsKeyboard(_ session: EditSession<Row>) -> Bool {
        guard let responder = view.window?.firstResponder else { return false }
        return owns(session, responder)
    }

    func owns(_ session: EditSession<Row>, _ responder: NSResponder) -> Bool {
        var view = responder as? NSView
        // A field that has the keyboard edits in the window's shared text view.
        if let text = responder as? NSTextView, text.isFieldEditor {
            view = text.delegate as? NSView
        }
        guard let view else { return false }
        return session.views.contains { view === $0 || view.isDescendant(of: $0) }
    }

    /// The fields in the order Tab takes them: the one that is first, the columns as they are
    /// arranged, then the second line.
    private func fields(of session: EditSession<Row>) -> [(column: String?, first: NSView)] {
        var cells = table.tableColumns.filter { !$0.isHidden }.compactMap { column in
            session.editors.cells[column.identifier.rawValue].map {
                (column: Optional(column.identifier.rawValue), view: $0)
            }
        }
        if let first = session.editors.first,
            let place = cells.firstIndex(where: { $0.column == first })
        {
            cells.insert(cells.remove(at: place), at: 0)
        }
        let second = session.editors.secondLine.map(Self.keyViews) ?? []
        return cells.compactMap { field in
            Self.keyViews(in: field.view).first.map { (field.column, $0) }
        } + second.map { (nil, $0) }
    }

    private static func keyViews(in view: NSView) -> [NSView] {
        if view.isHidden { return [] }
        // Tab stops at a button only where the person set the Mac to, or where the button says so.
        if view is NSButton, !view.canBecomeKeyView { return [] }
        if (view as? NSControl)?.isEnabled == false { return [] }
        if view.acceptsFirstResponder { return [view] }
        return view.subviews.flatMap(keyViews)
    }

    /// Tab goes round the row's fields and never leaves them half filled.
    @discardableResult private func linkFields() -> [(column: String?, first: NSView)] {
        guard let session else { return [] }
        let fields = fields(of: session)
        for (field, next) in zip(fields, fields.dropFirst() + fields.prefix(1)) {
            field.first.nextKeyView = next.first
        }
        return fields
    }

    func orderFields() { linkFields() }

    func focusEditor(at column: String?) {
        let fields = linkFields()
        let field = fields.first { $0.column == column && column != nil } ?? fields.first
        if let field { view.window?.makeFirstResponder(field.first) }
    }

    /// Return in a field that keeps it to itself, as text fields do.
    func fieldEnded(_ field: NSView, movement: NSTextMovement) {
        guard let session, movement == .return, owns(session, field) else { return }
        saveEdit()
        // The system then gives the keyboard to the table, where typing would jump to another row
        // while the fields are still open.
        Task { [weak self] in
            guard let self, self.session === session, !ownsKeyboard(session) else { return }
            view.window?.makeFirstResponder(field)
        }
    }

    func moveInEditor(backwards: Bool) {
        guard let session, let responder = view.window?.firstResponder else { return }
        let fields = fields(of: session).map(\.first)
        guard !fields.isEmpty else { return }
        let now = fields.firstIndex {
            ($0 === responder) || (responder as? NSView)?.isDescendant(of: $0) == true
        }
        let next = now.map { ($0 + (backwards ? fields.count - 1 : 1)) % fields.count } ?? 0
        view.window?.makeFirstResponder(fields[next])
    }

    func ownsEditor(_ responder: NSResponder) -> Bool {
        session.map { owns($0, responder) } ?? false
    }

    /// Places the second line and the problem under the fields they belong to.
    func layOutBelow(in cell: TableCellView) {
        guard let session, cell.below === session.below else { return }
        let edited = table.tableColumns.indices.filter {
            let column = table.tableColumns[$0]
            return !column.isHidden && session.editors.cells[column.identifier.rawValue] != nil
        }
        let aligned = session.editors.secondLine as? any ColumnAligned
        let shown = table.tableColumns.indices.filter { !table.tableColumns[$0].isHidden }
        let rects = (aligned == nil ? edited : shown).map {
            cell.convert(table.rect(ofColumn: $0), from: table)
        }
        let from = rects.map(\.minX).min() ?? 0
        let to = rects.map(\.maxX).max() ?? cell.bounds.width
        let height = session.extraHeight
        session.below.isHidden = height == 0
        session.below.frame = NSRect(
            x: from, y: cell.bounds.height - lineHeight - height, width: max(0, to - from),
            height: height)
        let problemHeight = session.problem.isHidden ? 0 : EditSession<Row>.problemHeight
        session.problem.frame = NSRect(
            x: 2, y: 2, width: max(0, to - from - 4), height: max(0, problemHeight - 4))
        if let second = session.editors.secondLine {
            let fitting = second.fittingSize.height
            let tall = fitting > 0 ? fitting : 22
            let before = session.secondHeight
            second.frame = NSRect(x: 0, y: height - tall - 2, width: to - from, height: tall)
            let columns = zip(shown, rects).map { index, rect in
                (
                    table.tableColumns[index].identifier.rawValue,
                    (rect.minX - from)...(rect.maxX - from)
                )
            }
            aligned?.align(to: Dictionary(columns) { first, _ in first })
            // At another width it can need another height, which the row gets after this pass.
            if session.secondHeight != before {
                Task { [weak self] in self?.editorResized() }
            }
        }
    }
}
