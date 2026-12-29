import AppKit
import PurserKit
import SwiftUI

// What the steps of an import share.

/// A line of a step's table: a group's heading, or a row of the file.
struct ImportNode<Row: Hashable & Sendable>: Identifiable, Hashable, Sendable {
    let id: String
    /// A heading's words; empty for a row.
    var title = ""
    var count = ""
    /// Something under it waits for the person.
    var needsPerson = false
    var row: Row?
    var lines: [ImportNode] = []

    static func group(
        _ id: String, title: String, count: String, needsPerson: Bool, lines: [ImportNode]
    ) -> ImportNode {
        ImportNode(
            id: "group." + id, title: title, count: count, needsPerson: needsPerson, lines: lines)
    }

    static func row(_ id: String, _ row: Row) -> ImportNode {
        ImportNode(id: "row." + id, row: row)
    }

    @MainActor var heading: CellContent {
        CellContent(
            view: ImportHeadingCell("\(title) · \(count)", needsPerson: needsPerson),
            copyText: title)
    }
}

/// A group's heading. Nothing else is in its row, so it may be longer than the first column.
private final class ImportHeadingCell: NSTableCellView {
    private let words: NSTextField
    private let sign = NSImageView()

    init(_ text: String, needsPerson: Bool) {
        words = NSTextField(labelWithString: text)
        super.init(frame: .zero)
        clipsToBounds = false
        words.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        addSubview(words)
        // The table's own sentence says it.
        words.setAccessibilityElement(false)
        sign.setAccessibilityElement(false)
        guard needsPerson else { return }
        sign.image = NSImage(
            systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
        sign.contentTintColor = .secondaryLabelColor
        addSubview(sign)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override func layout() {
        super.layout()
        let size = words.fittingSize
        var x: CGFloat = 2
        if sign.superview != nil {
            sign.frame = NSRect(x: x, y: bounds.midY - 8, width: 16, height: 16)
            x += 20
        }
        words.frame = NSRect(
            x: x, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
    }
}

/// The table of a step: groups that are open, with a control in each row. Space and a double-click
/// open the control of the selected row; Return goes on to the next step.
@MainActor
final class ImportTable<Row: Hashable & Sendable> {
    let table: TableController<ImportNode<Row>>
    let selected = PaneSelection<Row>()
    /// Gives the row's control the keyboard, or opens it.
    var onControl: ((Row) -> Void)?
    var onReturn: (() -> Void)?
    private var known: Set<String> = []
    private var hasSelected = false

    init(
        name: String, label: String, defaults: UserDefaults,
        columns: [TableColumn<ImportNode<Row>>], words: (one: String, many: String),
        empty: String
    ) {
        table = TableController(
            name: name, columns: columns, children: { $0.lines.isEmpty ? nil : $0.lines },
            defaults: defaults)
        table.table.allowsMultipleSelection = false
        table.table.setAccessibilityLabel(label)
        table.isGroup = { $0.row == nil }
        table.linesPerRow = 2
        table.rowWords = words
        table.show(empty: empty)
        table.typeSelect = { $0.row == nil ? $0.title : columns[0].cell($0).text }
        table.onSelect = { [selected] in selected.row = $0.first?.row }
        table.onPreview = { [weak self] in $0.row.map { self?.onControl?($0) } }
        table.onOpen = { [weak self] in
            // The kit says the same for both.
            if NSApp.currentEvent?.type == .keyDown {
                self?.onReturn?()
            } else if let row = $0.row {
                self?.onControl?(row)
            }
        }
    }

    func show(_ nodes: [ImportNode<Row>]) {
        guard nodes != table.given else { return }
        // A group is open when it first comes; one the person closed stays closed.
        for node in nodes where known.insert(node.id).inserted {
            table.openPaths.insert([node.id])
        }
        let row = selected.row
        table.setRows(nodes)
        if !hasSelected, let first = nodes.first?.lines.first {
            hasSelected = true
            table.select(first.id, scroll: false)
        }
        selected.row = table.selection.first?.row ?? (nodes.isEmpty ? nil : row)
    }

    func select(_ id: String) { table.select("row." + id, scroll: true) }
}

/// A step's table among SwiftUI views, in the room there is.
struct ImportTableView<Row: Hashable & Sendable>: NSViewControllerRepresentable {
    let table: ImportTable<Row>
    let nodes: [ImportNode<Row>]

    func makeNSViewController(context: Context) -> TableController<ImportNode<Row>> { table.table }

    func updateNSViewController(
        _: TableController<ImportNode<Row>>, context: Context
    ) {
        // A selection the table reports back must not change a view that is being updated.
        Task { table.show(nodes) }
    }
}

/// A list that is as tall as its rows, in a step that scrolls.
struct ImportList<Row: Identifiable & Sendable & Equatable>: View {
    let table: TableController<Row>
    let rows: [Row]

    var body: some View {
        Fitted(table: table, rows: rows).border(Color(nsColor: .separatorColor))
    }

    private struct Fitted: NSViewControllerRepresentable {
        let table: TableController<Row>
        let rows: [Row]

        func makeNSViewController(context: Context) -> TableController<Row> { table }

        func updateNSViewController(_ table: TableController<Row>, context: Context) {
            if table.given != rows { table.setRows(rows) }
        }

        func sizeThatFits(
            _ proposal: ProposedViewSize, nsViewController: TableController<Row>, context: Context
        ) -> CGSize? {
            CGSize(width: proposal.width ?? 400, height: nsViewController.fittedHeight)
        }
    }
}

/// Something to read before going on, or that went wrong, with what to do about it.
struct ImportNotice<Actions: View>: View {
    enum Tone { case warning, failure, done }

    let tone: Tone
    let title: String
    var text = ""
    var detail: String?
    @ViewBuilder let actions: Actions

    var body: some View {
        GroupBox {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                        if !text.isEmpty { Text(text) }
                        if let detail {
                            Text(detail).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    actions
                }
                Spacer(minLength: 0)
            }
            .padding(6)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private var symbol: String {
        switch tone {
        case .warning: "exclamationmark.triangle.fill"
        case .failure: "exclamationmark.octagon.fill"
        case .done: "checkmark.circle.fill"
        }
    }

    private var color: Color {
        switch tone {
        case .warning: .readableOrange
        case .failure: .readableRed
        case .done: .readableGreen
        }
    }
}

extension ImportNotice where Actions == EmptyView {
    init(tone: Tone, title: String, text: String = "", detail: String? = nil) {
        self.init(tone: tone, title: title, text: text, detail: detail) {}
    }
}

/// Something that takes a while and tells nothing of how far it is.
struct ImportWait: View {
    let title: String
    var text: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            ProgressView().progressViewStyle(.linear).accessibilityLabel(title)
            if let text {
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: 460, alignment: .leading)
    }
}

/// What a disclosure hides.
struct ImportDisclosure<Content: View>: View {
    let title: String
    @State private var isOpen = false
    @ViewBuilder let content: Content

    var body: some View {
        DisclosureGroup(isExpanded: $isOpen) {
            content.padding(.top, 6).frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(title)
        }
    }
}

/// The step's own scrolling, and its margins.
struct ImportScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
        }
    }
}

/// A step that is a table with things around it: the table takes the room there is, and where
/// there is too little the step scrolls.
struct ImportTableStep<Content: View>: View {
    static var leastTable: CGFloat { 150 }
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { room in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) { content }
                    .padding(20)
                    .frame(minHeight: room.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// The columns that hold numbers, after an account's name.
extension TableController where Row == ImportReview.AccountLine {
    static func importAccounts(
        _ name: String, label: String, first: String, numbers: [String], defaults: UserDefaults
    ) -> TableController<Row> {
        var account = TableColumn<Row>("name", first) { CellContent($0.name) }
        account.width = 180
        let columns =
            [account]
            + numbers.enumerated().map { index, title in
                var column = TableColumn<Row>("n\(index)", title, kind: .amount) {
                    let isThere = $0.numbers.indices.contains(index)
                    return CellContent(isThere ? $0.numbers[index] : "")
                }
                column.width = 86
                return column
            }
        let table = TableController<Row>(
            name: name, columns: columns, fitted: true, defaults: defaults)
        table.table.setAccessibilityLabel(label)
        table.spoken = { PaneTable<Row>.words(for: $0, in: columns) }
        return table
    }
}
