import AppKit

/// One line of a table or an outline, or the place of one that is not read yet. The outline knows
/// its lines by these objects, so a row keeps its object for as long as it is in the table.
@MainActor
class TableNode: NSObject {
    fileprivate(set) weak var parent: TableNode?
    var index: Int

    init(parent: TableNode?, index: Int) {
        self.parent = parent
        self.index = index
    }

    /// The top-level line this one is under, or itself.
    var root: TableNode { parent?.root ?? self }
}

/// What the Columns and Sort By menus need of a table.
@MainActor
protocol TableChoices: AnyObject {
    /// None for a list without columns.
    var columnChoices: [TableColumnChoice] { get }
    var sortChoices: [TableColumnChoice] { get }
    var sort: TableSort? { get }
    func toggleColumn(_ id: String)
    func sort(by id: String)
    var canCopy: Bool { get }
    /// The selected rows as text, nil when they cannot be copied.
    var copiedText: String? { get }
    var canShare: Bool { get }
    var shareRequest: ShareRequest? { get }
    /// What a page puts above the columns in the Columns menu: its sets of them.
    var setItems: [NSMenuItem] { get }
}

extension TableChoices {
    var copiedText: String? { nil }
    var canShare: Bool { false }
    var shareRequest: ShareRequest? { nil }
    var setItems: [NSMenuItem] { [] }
    var sortChoices: [TableColumnChoice] { columnChoices.filter(\.sortable) }
}

/// What the views need of the table's controller, which is generic and so cannot be their data
/// source or delegate itself.
@MainActor
protocol TableHost: TableChoices {
    // Rows
    func lineCount(under parent: TableNode?) -> Int
    func line(_ index: Int, under parent: TableNode?) -> TableNode
    func canOpen(_ node: TableNode) -> Bool
    var hasGroups: Bool { get }
    func canSelect(_ node: TableNode) -> Bool
    func height(of node: TableNode) -> CGFloat
    func node(atRow row: Int) -> TableNode?
    /// As tall as its rows, on a page that scrolls.
    var isFitted: Bool { get }
    /// The system scrolled to a row: a table that does not scroll itself passes it on.
    func reveal(row: Int)

    // Views
    func rowView(for node: TableNode) -> TableRowView
    func cellView(for node: TableNode, column: NSTableColumn) -> NSView?
    func layOutBelow(in cell: TableCellView)

    // What the person does
    func selectionChanged()
    func sortChanged()
    func columnsChanged()
    func columnResized(_ id: String?)
    func opened(_ node: TableNode, _ isOpen: Bool)
    func handleKey(_ event: NSEvent) -> Bool
    /// Makes Tab go round the fields of the row that is edited, if one is.
    func orderFields()
    func cancel() -> Bool
    func doubleClick(row: Int, column: Int)
    func click(onSignIn view: NSView)
    func showMore(from button: NSView)
    func menu(forRow row: Int) -> NSMenu?
    func ownsEditor(_ responder: NSResponder) -> Bool
    func fieldEnded(_ field: NSView, movement: NSTextMovement)
    func scrolled()
    /// The person scrolled.
    func personMoved()
    /// The part of the window for the rows has another size.
    func roomChanged()

    // Type-to-select
    func typeSelectText(_ node: TableNode) -> String?
    func typed()

    // Copy and drag
    func copyRows()
    func dragWriter(forRow row: Int) -> (any NSPasteboardWriting)?
    /// `rows` go along as items of their own.
    func dragBegan(_ session: NSDraggingSession, at point: NSPoint, rows: Int)
}

/// A column as the Columns and Sort By menus list it.
struct TableColumnChoice {
    let id: String
    let title: String
    let isShown: Bool
    let canHide: Bool
    let sortable: Bool
}

/// The table's data source, delegate and target.
@MainActor
final class TableBridge: NSObject {
    weak var host: (any TableHost)?

    @objc func doubleClicked(_ table: NSTableView) {
        guard table.clickedRow >= 0 else { return }
        host?.doubleClick(row: table.clickedRow, column: table.clickedColumn)
    }

    @objc func signClicked(_ button: NSButton) { host?.click(onSignIn: button) }

    @objc func scrolled(_ notification: Notification) { host?.scrolled() }
    @objc func personScrolled(_ notification: Notification) { host?.personMoved() }
    @objc func resized(_ notification: Notification) { host?.roomChanged() }

    @objc func fieldEnded(_ notification: Notification) {
        guard let field = notification.object as? NSView,
            let code = notification.userInfo?["NSTextMovement"] as? Int,
            let movement = NSTextMovement(rawValue: code)
        else { return }
        host?.fieldEnded(field, movement: movement)
    }

    @objc func moreClicked(_ button: NSButton) { host?.showMore(from: button) }
}

extension TableBridge: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { host?.lineCount(under: nil) ?? 0 }

    func tableView(
        _ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int
    ) -> NSView? {
        guard let host, let tableColumn, let node = host.node(atRow: row) else { return nil }
        return host.cellView(for: node, column: tableColumn)
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        guard let host, let node = host.node(atRow: row) else { return nil }
        return host.rowView(for: node)
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard let host, let node = host.node(atRow: row) else { return tableView.rowHeight }
        return host.height(of: node)
    }

    func tableView(
        _ tableView: NSTableView, selectionIndexesForProposedSelection proposed: IndexSet
    ) -> IndexSet {
        selectable(proposed)
    }

    func tableViewSelectionDidChange(_ notification: Notification) { host?.selectionChanged() }

    func tableView(
        _ tableView: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]
    ) { host?.sortChanged() }

    func tableViewColumnDidMove(_ notification: Notification) { host?.columnsChanged() }

    func tableViewColumnDidResize(_ notification: Notification) {
        host?.columnResized(Self.column(in: notification))
    }

    func tableView(
        _ tableView: NSTableView, shouldReorderColumn from: Int, toColumn to: Int
    ) -> Bool { canMove(in: tableView, from: from, to: to) }

    func tableView(
        _ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int
    ) -> String? {
        host?.node(atRow: row).flatMap { host?.typeSelectText($0) }
    }

    func tableView(
        _ tableView: NSTableView, shouldTypeSelectFor event: NSEvent,
        withCurrentSearch searchString: String?
    ) -> Bool {
        host?.typed()
        return true
    }

    func tableView(
        _ tableView: NSTableView, pasteboardWriterForRow row: Int
    ) -> (any NSPasteboardWriting)? { host?.dragWriter(forRow: row) }

    func tableView(
        _ tableView: NSTableView, draggingSession session: NSDraggingSession,
        willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet
    ) { host?.dragBegan(session, at: screenPoint, rows: rowIndexes.count) }

    private func selectable(_ proposed: IndexSet) -> IndexSet {
        // Asked twice for each Select All, so a table without headings skips its 50,000 rows.
        guard let host, host.hasGroups else { return proposed }
        return proposed.filteredIndexSet { host.node(atRow: $0).map(host.canSelect) ?? false }
    }

    /// The ⋯ column stays at the trailing edge.
    private func canMove(in table: NSTableView, from: Int, to: Int) -> Bool {
        let more = table.column(withIdentifier: .moreColumn)
        return more < 0 || (from != more && to != more)
    }
}

extension TableBridge: NSOutlineViewDataSource, NSOutlineViewDelegate {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        host?.lineCount(under: item as? TableNode) ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        host?.line(index, under: item as? TableNode) ?? TableNode(parent: nil, index: index)
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? TableNode).flatMap { host?.canOpen($0) } ?? false
    }

    func outlineView(
        _ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any
    ) -> NSView? {
        guard let host, let tableColumn, let node = item as? TableNode else { return nil }
        return host.cellView(for: node, column: tableColumn)
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        (item as? TableNode).flatMap { host?.rowView(for: $0) }
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        (item as? TableNode).flatMap { host?.height(of: $0) } ?? outlineView.rowHeight
    }

    func outlineView(
        _ outlineView: NSOutlineView, selectionIndexesForProposedSelection proposed: IndexSet
    ) -> IndexSet { selectable(proposed) }

    func outlineViewSelectionDidChange(_ notification: Notification) { host?.selectionChanged() }

    func outlineView(
        _ outlineView: NSOutlineView, sortDescriptorsDidChange old: [NSSortDescriptor]
    ) { host?.sortChanged() }

    func outlineViewColumnDidMove(_ notification: Notification) { host?.columnsChanged() }

    func outlineViewColumnDidResize(_ notification: Notification) {
        host?.columnResized(Self.column(in: notification))
    }

    private static func column(in notification: Notification) -> String? {
        (notification.userInfo?["NSTableColumn"] as? NSTableColumn)?.identifier.rawValue
    }

    func outlineView(
        _ outlineView: NSOutlineView, shouldReorderColumn from: Int, toColumn to: Int
    ) -> Bool { canMove(in: outlineView, from: from, to: to) }

    func outlineViewItemDidExpand(_ notification: Notification) { opened(notification, true) }

    func outlineViewItemDidCollapse(_ notification: Notification) { opened(notification, false) }

    private func opened(_ notification: Notification, _ isOpen: Bool) {
        if let node = notification.userInfo?["NSObject"] as? TableNode {
            host?.opened(node, isOpen)
        }
    }

    func outlineView(
        _ outlineView: NSOutlineView, typeSelectStringFor tableColumn: NSTableColumn?, item: Any
    ) -> String? { (item as? TableNode).flatMap { host?.typeSelectText($0) } }

    func outlineView(
        _ outlineView: NSOutlineView, shouldTypeSelectFor event: NSEvent,
        withCurrentSearch searchString: String?
    ) -> Bool {
        host?.typed()
        return true
    }

    func outlineView(
        _ outlineView: NSOutlineView, pasteboardWriterForItem item: Any
    ) -> (any NSPasteboardWriting)? { host?.dragWriter(forRow: outlineView.row(forItem: item)) }

    func outlineView(
        _ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
        willBeginAt screenPoint: NSPoint, forItems draggedItems: [Any]
    ) { host?.dragBegan(session, at: screenPoint, rows: draggedItems.count) }
}

extension NSUserInterfaceItemIdentifier {
    static let moreColumn = NSUserInterfaceItemIdentifier("table.more")
}
