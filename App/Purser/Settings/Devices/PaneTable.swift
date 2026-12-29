import AppKit
import PurserKit
import SwiftUI

/// A table in a pane. The controls that act on its row stand under it, and Edit › Delete does what
/// its − does while the keyboard is in the table.
final class PaneTable<Row: Identifiable & Sendable & Equatable>: NSViewController,
    CommandHandling
{
    let table: TableController<Row>
    /// What the controls under the table act on.
    let selected = PaneSelection<Row>()
    /// Asks about the row and ends it.
    var onDelete: ((Row) -> Void)?
    var canDelete: (Row) -> Bool = { _ in true }
    /// Why it has no rows.
    private let empty: String

    init(
        name: String, label: String, defaults: UserDefaults, columns: [TableColumn<Row>],
        children: ((Row) -> [Row]?)? = nil,
        words: (one: String, many: String),
        empty: String, linesPerRow: Int = 1
    ) {
        self.empty = empty
        table = TableController(
            name: name, columns: columns, children: children, defaults: defaults)
        super.init(nibName: nil, bundle: nil)
        table.table.allowsMultipleSelection = false
        table.table.setAccessibilityLabel(label)
        table.rowWords = words
        table.linesPerRow = linesPerRow
        table.errorWords = { ErrorWords($0).sentence }
        table.spoken = { Self.words(for: $0, in: columns) }
        table.onSelect = { [selected] in selected.row = $0.first }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// What VoiceOver says of a row: its first column, then every other one after its title.
    static func words(for row: Row, in columns: [TableColumn<Row>]) -> String {
        columns.enumerated().compactMap { index, column in
            let cell = column.cell(row)
            let words = [cell.text, cell.secondary].compactMap(\.self).filter { !$0.isEmpty }
                .joined(separator: ", ")
            if words.isEmpty { return nil }
            return index == 0 ? words : "\(column.title) \(words)"
        }.joined(separator: "; ")
    }

    override func loadView() {
        view = NSView()
        addChild(table)
        table.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(table.view)
        NSLayoutConstraint.activate([
            table.view.topAnchor.constraint(equalTo: view.topAnchor),
            table.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            table.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            table.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    /// Nil while the rows are not read yet.
    func show(_ rows: [Row]?) {
        guard let rows else { return }
        table.show(empty: empty)
        if rows != table.given { table.setRows(rows) }
        // The row may have other values now, or be gone.
        selected.row = table.selection.first
    }

    /// The row the controls act on.
    func deleteSelected() {
        if let row = selected.row, canDelete(row) { onDelete?(row) }
    }

    func canPerform(_ command: CommandID) -> Bool {
        guard command == .delete, onDelete != nil, !table.isEditing, let row = selected.row
        else { return false }
        return canDelete(row)
    }

    func perform(_ command: CommandID) { if command == .delete { deleteSelected() } }
}

@MainActor @Observable final class PaneSelection<Row> {
    var row: Row?
}

/// The table in a pane's SwiftUI.
struct PaneTableView<Row: Identifiable & Sendable & Equatable>: View {
    let table: PaneTable<Row>
    let rows: [Row]?
    let problem: ErrorWords?
    /// Nil takes the room there is.
    var height: CGFloat? = 200

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Host(table: table, rows: rows)
                .frame(height: height)
                .border(Color(nsColor: .separatorColor))
            if let problem { FailureView(words: problem) }
        }
    }

    private struct Host: NSViewControllerRepresentable {
        let table: PaneTable<Row>
        let rows: [Row]?

        func makeNSViewController(context: Context) -> PaneTable<Row> { table }

        func updateNSViewController(_ table: PaneTable<Row>, context: Context) {
            // A selection the table reports back must not change a view that is being updated.
            Task { table.show(rows) }
        }
    }
}

/// + or − under a table.
struct PaneSign: View {
    let symbol: String
    /// What it does, for its help tag and VoiceOver.
    let title: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 14, height: 14)
        }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }
}

/// A command of a row's context menu.
final class PaneMenuItem: NSMenuItem, NSMenuItemValidation {
    private let act: () -> Void
    private let isOn: Bool

    init(_ title: String, isOn: Bool = true, act: @escaping () -> Void) {
        self.act = act
        self.isOn = isOn
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not from a nib") }

    @objc private func run() { act() }
    func validateMenuItem(_: NSMenuItem) -> Bool { isOn }
}
