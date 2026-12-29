import AppKit
import PurserKit

// The two system views, each with the same few additions. They share no superclass below
// NSTableView, so what they add is one line each and the work is the host's.

/// A fitted table's: the wheel scrolls the page it is on.
final class FittedScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
}

extension NSScrollView {
    /// With Keyboard Navigation on, a scroll bar that is always shown is a stop for Tab and says only
    /// a number. The list beside it scrolls by the arrows and Page Up and Page Down.
    func keepScrollBarsFromTab() {
        verticalScroller?.refusesFirstResponder = true
        horizontalScroller?.refusesFirstResponder = true
    }
}

extension NSTableView {
    /// After Tab went to a fitted table: the page scrolls to the row the arrows start from.
    func comeIntoSight() {
        guard numberOfRows > 0, let around = enclosingScrollView as? FittedScrollView
        else { return }
        around.scrollIntoSight(around.convert(rect(ofRow: max(selectedRow, 0)), from: self))
    }

    /// The part a person sees. A fitted table's `visibleRect` is all of it, seen or not.
    var seenRect: NSRect {
        guard let around = enclosingScrollView else { return visibleRect }
        return convert(around.visibleRect, from: around)
    }

    /// The system leaves the cells of a row nobody sees where its columns were.
    fileprivate func putCellsInColumns() {
        enumerateAvailableRowViews { view, row in
            guard row >= 0, row < numberOfRows else { return }
            for column in tableColumns.indices where !tableColumns[column].isHidden {
                guard let cell = view.view(atColumn: column) as? NSView else { continue }
                let place = view.convert(frameOfCell(atColumn: column, row: row), from: self)
                if cell.frame.minX != place.minX || cell.frame.width != place.width {
                    cell.frame.origin.x = place.minX
                    cell.frame.size.width = place.width
                }
            }
        }
    }
}

final class KitTableView: NSTableView, TableHosting, @MainActor NSServicesMenuRequestor {
    weak var host: (any TableHost)?
    var choices: (any TableChoices)? { host }

    override func scrollRowToVisible(_ row: Int) {
        super.scrollRowToVisible(row)
        host?.reveal(row: row)
    }

    /// A fitted table has few rows, and keeps a view for each of them. The system makes one for a row
    /// below the window whenever VoiceOver asks about it, and the whole page is laid out each time.
    override var visibleRect: NSRect { host?.isFitted == true ? bounds : super.visibleRect }

    override func tile() {
        super.tile()
        if host?.isFitted == true { putCellsInColumns() }
    }

    override func keyDown(with event: NSEvent) {
        Timing.untilDrawn("Key", sinceEvent: true)
        if host?.handleKey(event) != true { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) {
        if host?.cancel() != true {
            nextResponder?.tryToPerform(#selector(cancelOperation), with: sender)
        }
    }

    // Looks idle and is not. macOS 27 selects by dragging with gesture recognizers, which begin at the
    // row the pointer has reached by the time they notice the drag: a quick one missed its first row.
    // A table with a `mouseDown` of its own is tracked from the row that was pressed, as before.
    override func mouseDown(with event: NSEvent) { super.mouseDown(with: event) }

    override func menu(for event: NSEvent) -> NSMenu? {
        menu = host?.menu(forRow: row(at: convert(event.locationInWindow, from: nil)))
        return super.menu(for: event)
    }

    /// A drag from a selected row takes the selection along; one that starts elsewhere selects.
    override func canDragRows(with rowIndexes: IndexSet, at point: NSPoint) -> Bool {
        isRowSelected(row(at: point)) && super.canDragRows(with: rowIndexes, at: point)
    }

    override func validateProposedFirstResponder(
        _ responder: NSResponder, for event: NSEvent?
    ) -> Bool {
        isField(responder) || host?.ownsEditor(responder) == true
            || super.validateProposedFirstResponder(responder, for: event)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        validate(item) ?? super.validateUserInterfaceItem(item)
    }

    func orderFields() { host?.orderFields() }

    @objc func copy(_ sender: Any?) { host?.copyRows() }

    override func validRequestor(
        forSendType sent: NSPasteboard.PasteboardType?,
        returnType returned: NSPasteboard.PasteboardType?
    ) -> Any? {
        canSend(sent, returning: returned)
            ? self : super.validRequestor(forSendType: sent, returnType: returned)
    }

    func writeSelection(
        to board: NSPasteboard, types: [NSPasteboard.PasteboardType]
    ) -> Bool { send(to: board, types) }

    func toggleTableColumn(_ item: NSMenuItem) {
        (item.representedObject as? String).map { host?.toggleColumn($0) }
    }

    func sortTableByColumn(_ item: NSMenuItem) {
        (item.representedObject as? String).map { host?.sort(by: $0) }
    }
}

final class KitOutlineView: NSOutlineView, TableHosting, @MainActor NSServicesMenuRequestor {
    weak var host: (any TableHost)?
    var choices: (any TableChoices)? { host }

    override func scrollRowToVisible(_ row: Int) {
        super.scrollRowToVisible(row)
        host?.reveal(row: row)
    }

    /// A fitted table has few rows, and keeps a view for each of them. The system makes one for a row
    /// below the window whenever VoiceOver asks about it, and the whole page is laid out each time.
    override var visibleRect: NSRect { host?.isFitted == true ? bounds : super.visibleRect }

    override func tile() {
        super.tile()
        if host?.isFitted == true { putCellsInColumns() }
    }

    override func keyDown(with event: NSEvent) {
        Timing.untilDrawn("Key", sinceEvent: true)
        if host?.handleKey(event) != true { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) {
        if host?.cancel() != true {
            nextResponder?.tryToPerform(#selector(cancelOperation), with: sender)
        }
    }

    // Looks idle and is not. macOS 27 selects by dragging with gesture recognizers, which begin at the
    // row the pointer has reached by the time they notice the drag: a quick one missed its first row.
    // A table with a `mouseDown` of its own is tracked from the row that was pressed, as before.
    override func mouseDown(with event: NSEvent) { super.mouseDown(with: event) }

    override func menu(for event: NSEvent) -> NSMenu? {
        menu = host?.menu(forRow: row(at: convert(event.locationInWindow, from: nil)))
        return super.menu(for: event)
    }

    /// A drag from a selected row takes the selection along; one that starts elsewhere selects.
    override func canDragRows(with rowIndexes: IndexSet, at point: NSPoint) -> Bool {
        isRowSelected(row(at: point)) && super.canDragRows(with: rowIndexes, at: point)
    }

    override func validateProposedFirstResponder(
        _ responder: NSResponder, for event: NSEvent?
    ) -> Bool {
        isField(responder) || host?.ownsEditor(responder) == true
            || super.validateProposedFirstResponder(responder, for: event)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        validate(item) ?? super.validateUserInterfaceItem(item)
    }

    func orderFields() { host?.orderFields() }

    @objc func copy(_ sender: Any?) { host?.copyRows() }

    override func validRequestor(
        forSendType sent: NSPasteboard.PasteboardType?,
        returnType returned: NSPasteboard.PasteboardType?
    ) -> Any? {
        canSend(sent, returning: returned)
            ? self : super.validRequestor(forSendType: sent, returnType: returned)
    }

    func writeSelection(
        to board: NSPasteboard, types: [NSPasteboard.PasteboardType]
    ) -> Bool { send(to: board, types) }

    func toggleTableColumn(_ item: NSMenuItem) {
        (item.representedObject as? String).map { host?.toggleColumn($0) }
    }

    func sortTableByColumn(_ item: NSMenuItem) {
        (item.representedObject as? String).map { host?.sort(by: $0) }
    }
}
