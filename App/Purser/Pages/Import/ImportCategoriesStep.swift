import AppKit
import PurserKit
import SwiftUI

/// The Categories step: where each category of the file goes.
struct ImportCategoriesStep: View {
    let flow: ImportFlow
    let categories: ImportCategoriesTable

    var body: some View {
        @Bindable var flow = flow
        ImportTableStep {
            Text(flow.categoriesSummary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                TextField("Filter categories", text: $flow.categoryFilter)
                    .accessibilityLabel("Filter categories")
                    .frame(minWidth: 120, maxWidth: 220)
                Picker("Show", selection: $flow.categoryGroup) {
                    Text("Needs You (\(flow.left(in: .categories)))")
                        .tag(ImportCategoryGroup?.some(.unplaced))
                    Text("New").tag(ImportCategoryGroup?.some(.created))
                    Text("All").tag(ImportCategoryGroup?.none)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer(minLength: 0)
            }
            ImportTableView(table: categories.list, nodes: categories.nodes)
                .frame(minHeight: ImportTableStep<EmptyView>.leastTable, maxHeight: .infinity)
                .border(Color(nsColor: .separatorColor))
            if let row = categories.selectedRow, row.hasLongOutcome {
                ImportLine(text: "\(row.category.name): \(row.outcome)", isDone: false)
            }
        }
        .disabled(flow.isLocked)
    }
}

/// The table of categories, with a field in each row that completes a category's name.
@MainActor @Observable
final class ImportCategoriesTable {
    let flow: ImportFlow
    @ObservationIgnored let list: ImportTable<ImportCategoryRow>
    @ObservationIgnored private let cells = ImportCategoryCells()

    init(flow: ImportFlow, defaults: UserDefaults) {
        self.flow = flow
        let cells = cells
        typealias Node = ImportNode<ImportCategoryRow>
        var name = TableColumn<Node>(
            "category", flow.isQuicken ? "Quicken category" : "File category"
        ) {
            guard let row = $0.row else { return $0.heading }
            return CellContent(row.category.name, help: row.category.name)
        }
        name.width = 170
        name.leastWidth = 130
        var lines = TableColumn<Node>("lines", "Lines", kind: .amount) {
            CellContent($0.row?.lines ?? "")
        }
        lines.width = 48
        lines.leastWidth = 44
        var total = TableColumn<Node>("total", "Total", kind: .amount) {
            CellContent($0.row?.total ?? "")
        }
        total.width = 88
        total.leastWidth = 84
        var target = TableColumn<Node>("target", "Goes to") {
            guard let row = $0.row else { return CellContent() }
            let cell = cells.cell(for: row, in: flow)
            return CellContent(view: cell, copyText: cell.text)
        }
        target.width = 260
        target.leastWidth = 190
        list = ImportTable(
            name: "import.categories", label: "Categories", defaults: defaults,
            columns: [name, lines, total, target], words: ("category", "categories"),
            empty: "No categories match this filter")
        list.table.spoken = { node in
            guard let row = node.row else { return "\(node.title), \(node.count)" }
            let text = cells.cell(for: row, in: flow).text
            return [
                row.category.name, "\(row.lines) lines", row.total,
                text.isEmpty ? "" : "goes to \(text)", row.outcome,
            ].filter { !$0.isEmpty }.joined(separator: ", ")
        }
        list.onControl = { [cells] in cells.focus($0) }
        list.onReturn = { [flow] in flow.canContinue ? flow.goOn() : NSSound.beep() }
        cells.onPlaced = { [weak self] in self?.placed($0) }
    }

    var nodes: [ImportNode<ImportCategoryRow>] {
        flow.categoryGroups.map { group in
            .group(
                "\(group.group)", title: group.group.title, count: flow.values.number(group.count),
                needsPerson: group.group == .unplaced,
                lines: group.rows.map { .row($0.id, $0) })
        }
    }

    /// As it is now, not as it was when it was selected.
    var selectedRow: ImportCategoryRow? {
        guard let id = list.selected.row?.id else { return nil }
        return flow.categoryGroups.lazy.flatMap(\.rows).first { $0.id == id }
    }

    /// The row may stand in another group now. The keyboard goes back to the table, on the row.
    private func placed(_ id: String) {
        list.show(nodes)
        list.select(id)
        let table = list.table.table
        table.window?.makeFirstResponder(table)
    }
}

/// The fields in the rows of categories, made when a row is first seen.
@MainActor
final class ImportCategoryCells {
    /// A category has gone somewhere else.
    var onPlaced: ((String) -> Void)?
    private var cells: [String: ImportCategoryCell] = [:]

    func cell(for row: ImportCategoryRow, in flow: ImportFlow) -> ImportCategoryCell {
        let list = row.list(flow.categories)
        let cell = cells[row.id] ?? ImportCategoryCell(row, list: list)
        cells[row.id] = cell
        cell.show(row, list: list, isEnabled: !flow.isLocked) { [weak self, weak flow] value in
            flow?.place(row.category, value)
            self?.onPlaced?(row.id)
        }
        return cell
    }

    func focus(_ row: ImportCategoryRow) {
        guard let field = cells[row.id]?.field, field.isEnabled else { return }
        field.window?.makeFirstResponder(field)
    }
}

/// A category field, and under it what its choice comes to. A choice counts once the person leaves
/// the field or closes its list: every letter on the way to a name would be one too.
final class ImportCategoryCell: NSTableCellView {
    let field: CategoryField
    private let words = NSTextField(labelWithString: "")
    private var value: String?
    private var place: (String) -> Void = { _ in }
    private var dismissal: (any NSObjectProtocol)?

    var text: String { field.stringValue }

    init(_ row: ImportCategoryRow, list: CategoryList) {
        field = CategoryField(value: row.value, list: list)
        value = row.value
        super.init(frame: .zero)
        field.controlSize = .small
        field.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        field.placeholderString = "Choose where these go…"
        field.setAccessibilityLabel("\(row.category.name) goes to")
        words.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        words.textColor = .secondaryLabelColor
        words.lineBreakMode = .byTruncatingTail
        addSubview(field)
        addSubview(words)
        field.onEditingEnd = { [weak self] in self?.take() }
        dismissal = NotificationCenter.default.addObserver(
            forName: NSComboBox.willDismissNotification, object: field, queue: .main
        ) { [weak self] _ in
            // The combo box writes its choice after it says that its list closes.
            Task { @MainActor in self?.take() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit { dismissal.map(NotificationCenter.default.removeObserver) }

    func show(
        _ row: ImportCategoryRow, list: CategoryList, isEnabled: Bool,
        place: @escaping (String) -> Void
    ) {
        self.place = place
        if field.list.choices != list.choices { field.list = list }
        if value != row.value {
            value = row.value
            field.value = row.value
        }
        field.isEnabled = isEnabled
        words.stringValue = row.outcome
        words.toolTip = row.outcome
        words.isHidden = row.outcome.isEmpty
        needsLayout = true
    }

    func take() {
        guard let chosen = field.value else {
            // A name that is none goes back to what it was.
            field.value = value
            if value == nil { field.stringValue = "" }
            return
        }
        guard chosen != value else { return }
        value = chosen
        place(chosen)
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { words.textColor = ImportTargetCell.quiet(on: backgroundStyle) }
    }

    override func layout() {
        super.layout()
        let height = field.intrinsicContentSize.height
        let wordsHeight = words.stringValue.isEmpty ? 0 : words.intrinsicContentSize.height
        let top = bounds.midY + (height + wordsHeight) / 2
        field.frame = NSRect(x: 0, y: top - height, width: min(bounds.width, 300), height: height)
        words.frame = NSRect(
            x: 2, y: top - height - wordsHeight, width: max(0, bounds.width - 4),
            height: wordsHeight)
    }
}
