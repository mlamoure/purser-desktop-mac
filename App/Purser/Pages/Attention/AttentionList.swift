import AppKit
import PurserKit
import SwiftUI

/// The types with their items as one list. The selected item is the open one.
final class AttentionList: NSViewController {
    /// What one row shows.
    enum Line: Equatable {
        case note(String)
        /// A type, without its items.
        case heading(AttentionSection)
        case message(type: String, AttentionSection.Message)
        case item(AttentionItem, isOpen: Bool)
        case more(type: String, Int)

        var id: String {
            switch self {
            case .note: "note"
            case .heading(let section): "heading:\(section.id)"
            case .message(let type, _): "message:\(type)"
            case .item(let item, _): item.id
            case .more(let type, _): "more:\(type)"
            }
        }

        var item: AttentionItem? { if case .item(let item, _) = self { item } else { nil } }
    }

    let table = AttentionTable()
    /// The person chose an item.
    var onOpen: (String) -> Void = { _ in }
    /// What the lines' buttons do.
    var actions = AttentionActions()
    var values = Values(locale: .autoupdatingCurrent, timeZone: .autoupdatingCurrent) {
        didSet { heights = [:] }
    }

    private(set) var lines: [Line] = []
    private var heights: [String: (line: Line, width: CGFloat, height: CGFloat)] = [:]
    private var isApplying = false
    private let scrollView: NSScrollView
    /// As tall as its rows, on a page that scrolls. The page gives it the height `onFit` says.
    private let isFitted: Bool
    var onFit: (CGFloat) -> Void = { _ in }
    private var fitted: CGFloat = 0
    /// Where a restored list starts, until it is read.
    private var awaited: Place?

    /// The line at the top: its ID, its place among the lines, and how far of it is out of sight.
    struct Place: Codable, Equatable {
        var id: String
        var index: Int
        var offset: CGFloat
    }
    private let sizer = NSHostingController(rootView: AnyView(EmptyView()))

    static let lineHeight: CGFloat = 28

    init(isFitted: Bool = false) {
        self.isFitted = isFitted
        scrollView = isFitted ? FittedScrollView() : NSScrollView()
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override func loadView() {
        let column = NSTableColumn(identifier: .init("item"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityIdentifier(isFitted ? "overview.attention" : "attention.list")
        table.setAccessibilityLabel("Needs attention")
        table.onStep = { [weak self] in self?.step($0) }
        scrollView.documentView = table
        view = scrollView
        if isFitted {
            table.backgroundColor = .clear
            scrollView.drawsBackground = false
            scrollView.automaticallyAdjustsContentInsets = false
            scrollView.verticalScrollElasticity = .none
        } else {
            scrollView.hasVerticalScroller = true
            scrollView.autohidesScrollers = true
            scrollView.keepScrollBarsFromTab()
        }
    }

    // MARK: Where it is scrolled to

    var place: Place? {
        if let awaited { return awaited }
        let top = scrollView.contentView.bounds.minY + scrollView.contentInsets.top
        let row = table.row(at: NSPoint(x: 1, y: max(top, 1)))
        guard lines.indices.contains(row) else { return nil }
        return Place(id: lines[row].id, index: row, offset: top - table.rect(ofRow: row).minY)
    }

    func restore(_ place: Place) { awaited = place }

    /// To the line it started with, or to its place when it is gone. `isRead` when no line is still
    /// to come: until then it is only on its way.
    func scrollBack(isRead: Bool) {
        guard let place = awaited, !lines.isEmpty else { return }
        let row = lines.firstIndex { $0.id == place.id }
        if isRead { awaited = nil }
        view.layoutSubtreeIfNeeded()
        let line = table.rect(ofRow: row ?? min(place.index, lines.count - 1))
        let clip = scrollView.contentView
        let end = table.frame.height - clip.bounds.height + scrollView.contentInsets.bottom
        let start = -scrollView.contentInsets.top
        let top = line.minY + (row == nil ? 0 : place.offset) + start
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: max(start, min(top, end))))
        scrollView.reflectScrolledClipView(clip)
    }

    // MARK: Showing

    func show(_ new: [Line]) {
        let old = lines
        guard new != old else { return }
        let hadKeyboard = table.hasKeyboard
        let openBefore = old.first(where: \.isOpen)?.id
        lines = new
        isApplying = true
        let changes = new.map(\.id).difference(from: old.map(\.id))
        if changes.isEmpty {
            refresh(changedFrom: old)
        } else {
            table.beginUpdates()
            for change in changes {
                switch change {
                case .remove(let at, _, _): table.removeRows(at: [at], withAnimation: [])
                case .insert(let at, _, _): table.insertRows(at: [at], withAnimation: [])
                }
            }
            table.endUpdates()
            refresh(changedFrom: nil)
        }
        let open = new.firstIndex(where: \.isOpen)
        if let open {
            table.selectRowIndexes([open], byExtendingSelection: false)
        } else {
            table.deselectAll(nil)
        }
        isApplying = false
        // What had the keyboard may have gone with its row.
        if hadKeyboard, !table.hasKeyboard { view.window?.makeFirstResponder(table) }
        fit()
        if let open, new[open].id != openBefore { reveal(open) }
        announceRefusals(since: old)
    }

    /// A decision that was refused says so to VoiceOver, which stays where it is. Not when the list
    /// first shows a reason, nor for a cell that scrolls into sight.
    private func announceRefusals(since old: [Line]) {
        let known = Dictionary(old.map { ($0.id, $0.problem) }) { first, _ in first }
        for line in lines {
            guard let problem = line.problem, let before = known[line.id], before != problem
            else { continue }
            NSAccessibility.post(
                element: view.window ?? table as Any, notification: .announcementRequested,
                userInfo: [
                    .announcement: problem,
                    .priority: NSAccessibilityPriorityLevel.high.rawValue,
                ])
        }
    }

    /// Draws again what differs, in the views that are there, so that a field keeps what is typed.
    private func refresh(changedFrom old: [Line]?) {
        var changed = IndexSet()
        for (row, line) in lines.enumerated() where old?[row] != line {
            changed.insert(row)
            let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false)
            (cell as? AttentionCell)?.show(content(line), spoken: line.spoken)
        }
        withoutAnimation { table.noteHeightOfRows(withIndexesChanged: changed) }
    }

    private func withoutAnimation(_ change: () -> Void) {
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        change()
        NSAnimationContext.endGrouping()
    }

    private func content(_ line: Line) -> AnyView {
        AnyView(
            AttentionLineView(
                // The Overview has a heading of its own above it.
                line: line, actions: actions, isFirst: isFitted && line.id == lines.first?.id
            )
            .environment(\.values, values).id(line.id)
        )
    }

    /// A page that scrolls stays where it is until the person moves in the list.
    private func reveal(_ row: Int) {
        guard awaited == nil else { return }
        guard isFitted else { return table.scrollRowToVisible(row) }
        guard table.hasKeyboard else { return }
        // Once the page has made room for it.
        Task { [weak self] in
            guard let self, lines.indices.contains(row) else { return }
            scrollView.scrollToVisible(scrollView.convert(table.rect(ofRow: row), from: table))
        }
    }

    // MARK: Heights

    private func fit() {
        guard isFitted else { return }
        let height = lines.isEmpty ? 0 : table.rect(ofRow: lines.count - 1).maxY
        guard height != fitted else { return }
        fitted = height
        // Not while SwiftUI lays the page out.
        Task { [weak self] in self.map { $0.onFit($0.fitted) } }
    }

    private func height(of line: Line) -> CGFloat {
        if case .item(_, isOpen: false) = line { return Self.lineHeight }
        let width = table.tableColumns.first?.width ?? 600
        if let known = heights[line.id], known.line == line, known.width == width {
            return known.height
        }
        sizer.rootView = content(line)
        let size = sizer.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        let height = max(size.height.rounded(.up), Self.lineHeight)
        heights[line.id] = (line, width, height)
        return height
    }

    /// The view itself grew or shrank: a field shows a problem, or a menu's choice another line.
    private func grew(_ id: String, to height: CGFloat) {
        let height = max(height.rounded(.up), Self.lineHeight)
        guard let known = heights[id], abs(known.height - height) >= 1,
            let row = lines.firstIndex(where: { $0.id == id })
        else { return }
        if case .item(_, isOpen: false) = lines[row] { return }
        heights[id] = (known.line, known.width, height)
        withoutAnimation { table.noteHeightOfRows(withIndexesChanged: [row]) }
        fit()
    }

    // MARK: Moving

    /// To the next item, over the headings.
    func step(_ step: Int) {
        let items = lines.indices.filter { lines[$0].item != nil }
        guard let now = lines.firstIndex(where: \.isOpen).flatMap(items.firstIndex) else {
            if let first = items.first { onOpen(lines[first].id) }
            return
        }
        // At either end what is above or below may still be out of sight.
        awaited = nil
        guard items.indices.contains(now + step) else {
            return reveal(step < 0 ? 0 : lines.count - 1)
        }
        onOpen(lines[items[now + step]].id)
    }

    func focusOpenControl() -> Bool {
        table.focusControl(inRow: lines.firstIndex(where: \.isOpen) ?? -1)
    }
}

extension AttentionList.Line {
    var isOpen: Bool { if case .item(_, isOpen: true) = self { true } else { false } }

    /// Why the last decision about it was refused.
    var problem: String? {
        switch self {
        case .item(let item, _): item.problem
        case .heading(let section): section.problem
        default: nil
        }
    }

    /// What VoiceOver says when the row is selected: the open item with both sides of what it
    /// compares, how they differ, and what Return does.
    var spoken: String? {
        guard case .item(let item, let isOpen) = self else { return nil }
        guard isOpen, item.status == nil else { return item.spoken }
        let parts = [
            item.spoken, item.comparison?.spoken, item.problem,
            item.defaultButton.map { "Return: \($0.title)" },
        ]
        return parts.compactMap(\.self).joined(separator: ". ")
    }
}

extension AttentionList: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { lines.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let line = lines[row]
        let cell =
            tableView.makeView(withIdentifier: AttentionCell.identifier, owner: nil)
            as? AttentionCell ?? AttentionCell()
        cell.onHeight = { [weak self] in self?.grew(line.id, to: $0) }
        cell.show(content(line), spoken: line.spoken)
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        AttentionRowView()
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        lines.indices.contains(row) ? height(of: lines[row]) : Self.lineHeight
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        lines[row].item != nil
    }

    func tableView(
        _ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int
    ) -> String? { lines[row].item?.title }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isApplying else { return }
        if lines.indices.contains(table.selectedRow) {
            onOpen(lines[table.selectedRow].id)
        } else if let open = lines.firstIndex(where: \.isOpen) {
            // A click beside the items closes nothing.
            table.selectRowIndexes([open], byExtendingSelection: false)
        }
    }

    func tableViewColumnDidResize(_ notification: Notification) {
        guard !lines.isEmpty else { return }
        withoutAnimation {
            table.noteHeightOfRows(withIndexesChanged: IndexSet(lines.indices))
        }
        fit()
    }
}

/// VoiceOver goes from the cell to what the line holds, and not through a nameless group. Only while
/// a control in it has the keyboard is it an element: the system asks no other for that control, and
/// VoiceOver would read the whole row at each of its buttons.
private final class LineHost: NSHostingView<AnyView> {
    override func isAccessibilityElement() -> Bool {
        (window?.firstResponder as? NSView)?.isDescendant(of: self) == true
    }
}

/// Holds a line's SwiftUI view, and says how tall that would like to be.
private final class AttentionCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("attention.cell")

    var onHeight: (CGFloat) -> Void = { _ in }
    private let host = LineHost(rootView: AnyView(EmptyView()))

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.topAnchor.constraint(equalTo: topAnchor),
            host.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    func show(_ content: AnyView, spoken: String?) {
        setAccessibilityLabel(spoken)
        host.rootView = AnyView(
            content
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: { [weak self] height in
                    // Not while the table lays its rows out.
                    Task { self?.onHeight(height) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
    }
}
