import AppKit
import Combine
import PurserKit
import SwiftUI

/// One of the tables of Performance and Allocation. It belongs to the page and not to its views, so
/// that a selection outlives a redraw and the page's commands can ask for it.
@MainActor final class AnalysisList<Column: RawRepresentable<String> & Hashable & Sendable> {
    typealias Row = AnalysisRow<Column>
    typealias Shape = (column: Column, title: String, kind: ColumnKind, width: CGFloat)

    let table: TableController<Row>
    private let shapes: [Shape]
    /// The headings that say what was read.
    private var titles: [Column: String] = [:]

    init(
        _ name: String, label: String, rows: (one: String, many: String), columns: [Shape],
        sortable: Bool = true, isOutline: Bool = false, defaults: UserDefaults
    ) {
        shapes = columns
        table = TableController(
            name: name,
            columns: columns.map {
                Self.column($0, sortable: sortable, isName: $0.column == columns[0].column)
            },
            children: isOutline ? \.children : nil, fitted: true, defaults: defaults)
        table.table.setAccessibilityLabel(label)
        table.table.intercellSpacing.width = 8
        table.exportName = label
        table.rowWords = rows
        table.isTotal = \.isTotal
        table.typeSelect = { [name = columns[0].column] in $0.cells[name]?.text ?? "" }
        table.spoken = { [weak self] in self?.spoken($0) ?? "" }
    }

    private static func column(_ shape: Shape, sortable: Bool, isName: Bool) -> TableColumn<Row> {
        let id = shape.column
        var made = TableColumn<Row>(
            id.rawValue, shape.title, kind: shape.kind,
            sortable: sortable && shape.kind != .custom
        ) { row in
            if shape.kind == .custom { return CellContent(view: row.bar.map(StepBar.init)) }
            guard let cell = row.cells[id] else { return CellContent() }
            var content = CellContent(
                cell.text, secondary: cell.detail, color: cell.tone.textColor,
                copyText: cell.exact, help: cell.reason ?? (shape.kind == .text ? help(cell) : nil))
            if isName, let swatch = row.swatch {
                content.symbol = Swatch.image(swatch)
            }
            return content
        }
        made.width = shape.width
        made.leastWidth = 40
        // A bar has no words: on paper and in a file its column would be empty.
        made.isPrinted = shape.kind != .custom
        return made
    }

    /// A name can be cut short.
    private static func help(_ cell: HoldingCell) -> String {
        [cell.text, cell.detail].compactMap(\.self).joined(separator: "\n")
    }

    private func spoken(_ row: Row) -> String {
        row.spoken(
            shapes.filter { $0.kind != .custom }.map { ($0.column, titles[$0.column] ?? $0.title) })
    }

    /// Whether the table has these rows already: it gets them a moment after the model.
    func isShowing(_ rows: [Row]) -> Bool { rows.isEmpty || table.given == rows }

    /// Shows only these columns, under these headings.
    func show(columns: [Column]? = nil, titles: [Column: String] = [:]) {
        self.titles = titles
        for column in table.table.tableColumns {
            guard let id = Column(rawValue: column.identifier.rawValue) else { continue }
            if let columns {
                let isHidden = !columns.contains(id)
                if column.isHidden != isHidden { column.isHidden = isHidden }
            }
            if let title = titles[id], column.title != title {
                column.title = title
                table.table.headerView?.needsDisplay = true
            }
        }
    }

    /// Makes no column narrower than its figures and its heading, and answers how wide the table is
    /// then. A name may be cut: its help has all of it.
    func fit(to rows: [Row]) -> CGFloat {
        let all = rows.flatMap(\.all)
        let spacing = table.table.intercellSpacing.width
        return table.table.tableColumns.reduce(0) { total, column in
            guard !column.isHidden else { return total }
            guard let id = Column(rawValue: column.identifier.rawValue),
                let shape = shapes.first(where: { $0.column == id })
            else { return total + column.minWidth + spacing }
            guard shape.kind != .custom else {
                column.minWidth = 120
                return total + column.minWidth + spacing
            }
            let isName = shape.kind == .text
            let least = all.compactMap { row -> CGFloat? in
                guard let cell = row.cells[id] else { return nil }
                let words = TextWidth.figure(cell.text, bold: row.isTotal)
                let detail = cell.detail.map(TextWidth.small) ?? 0
                if isName { return min(words + 24, 200) }
                return table.linesPerRow > 1
                    ? max(words, detail)
                    : words + detail
                        + (detail > 0 ? 10 : 0)
            }
            let title = TextWidth.small(column.title) + 12
            column.minWidth = max(title, least.max() ?? 0) + TextWidth.margins
            return total + column.minWidth + spacing
        }
    }

    var hasKeyboard: Bool {
        table.isViewLoaded
            && (table.table.window?.firstResponder as? NSView)?.isDescendant(of: table.table)
                == true
    }
}

/// What a page asks of whichever of its tables has the keyboard.
@MainActor protocol AnalysisSelection: AnyObject {
    var hasKeyboard: Bool { get }
    var anchors: [AgentAnchor] { get }
    var holding: ClassifiedHolding? { get }
    func saveState() -> Data
    func restoreState(_ data: Data)
}

extension AnalysisList: AnalysisSelection {
    var anchors: [AgentAnchor] { table.selection.compactMap(\.anchor) }
    var holding: ClassifiedHolding? {
        table.selection.count == 1 ? table.selection[0].holding : nil
    }
    func saveState() -> Data { table.saveState() }
    func restoreState(_ data: Data) { table.restoreState(data) }
}

/// A table that is as tall as its rows, and moves sideways where the window is narrower than it.
struct AnalysisTable<Column: RawRepresentable<String> & Hashable & Sendable>: View {
    let list: AnalysisList<Column>
    let rows: [AnalysisRow<Column>]
    var columns: [Column]?
    var titles: [Column: String] = [:]
    @State private var room: CGFloat = 0
    @State private var needed: CGFloat = 0
    /// Rows were opened or closed, and the table is as tall as they are.
    @State private var opened = 0

    /// The table reaches this far past the words around it.
    private static var overhang: CGFloat { 10 }

    var body: some View {
        ScrollView(.horizontal) {
            GroupTable(
                table: list.table, rows: rows,
                show: { [opened] rows in
                    _ = opened
                    if list.table.given != rows { list.table.setRows(rows) }
                }
            ) {}
            .padding(.horizontal, Self.overhang)
            .frame(width: max(room, needed))
        }
        .onChange(of: rows, initial: true) { fit() }
        .onChange(of: columns) { fit() }
        .onChange(of: titles) { fit() }
        .onReceive(changes(NSOutlineView.itemDidExpandNotification)) { _ in opened += 1 }
        .onReceive(changes(NSOutlineView.itemDidCollapseNotification)) { _ in opened += 1 }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            room = $0
        }
        .padding(.horizontal, -Self.overhang)
    }

    /// Once the outline is done with it.
    private func changes(_ name: Notification.Name) -> some Publisher<Notification, Never> {
        NotificationCenter.default.publisher(for: name, object: list.table.table)
            .receive(on: DispatchQueue.main)
    }

    private func fit() {
        list.show(columns: columns, titles: titles)
        needed = list.fit(to: rows)
    }
}

/// The small square that stands for a class, as the charts draw it.
@MainActor enum Swatch {
    private static var made: [ChartTone: NSImage] = [:]

    static func image(_ tone: ChartTone) -> NSImage {
        if let image = made[tone] { return image }
        // Drawn anew for each appearance, so the colour follows the system's.
        let image = NSImage(size: NSSize(width: 10, height: 10), flipped: false) { bounds in
            NSColor(tone.color).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 2, yRadius: 2).fill()
            return true
        }
        made[tone] = image
        return image
    }
}

/// How far a step moved the value, on the width that all of them share.
private final class StepBar: NSView {
    private let bar: AnalysisBar

    init(_ bar: AnalysisBar) {
        self.bar = bar
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(bar.words)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        needsDisplay = true
    }

    private var color: NSColor {
        switch bar.tone {
        case .positive: .readableGreen
        case .negative: .readableRed
        case .secondary: .tertiaryLabelColor
        default: .secondaryLabelColor
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bar.end > bar.start else { return }
        let height = min(10, bounds.height)
        // The smallest change can still be seen.
        let width = max(2, (bar.end - bar.start) * bounds.width)
        let x = min(bar.start * bounds.width, bounds.width - width)
        color.setFill()
        NSBezierPath(
            roundedRect: NSRect(
                x: x, y: (bounds.height - height) / 2, width: width, height: height),
            xRadius: 2, yRadius: 2
        ).fill()
    }
}
