import PurserKit
import SwiftUI

/// A column set of the person's own: its name, which columns it has and their order.
struct ColumnSetSheet: View {
    @State var editor: ColumnSetEditor
    /// Shows the set that was saved.
    let saved: (SavedColumnSet) -> Void
    @State private var selection: HoldingColumn?
    @State private var isDeleting = false
    @Environment(\.sheet) private var sheet

    var body: some View {
        FormSheet(
            title: editor.title, action: "Save", isReady: { _ in editor.canSave }, save: save
        ) {
            FormRow("Name", field: "name") {
                TextField("Name", text: $editor.name)
                    .labelsHidden()
                    .frame(width: 260)
                    .accessibilityIdentifier("columnSet.name")
            }
            FormRow("Columns", field: "columns") {
                VStack(alignment: .leading, spacing: 8) {
                    list
                    HStack(spacing: 8) {
                        move("Move Up", by: -1, key: .upArrow, sign: "⌃⌘↑")
                        move("Move Down", by: 1, key: .downArrow, sign: "⌃⌘↓")
                        Spacer(minLength: 0)
                        if !editor.isNew {
                            Button("Delete Set…", role: .destructive) { isDeleting = true }
                                .accessibilityIdentifier("columnSet.delete")
                        }
                    }
                    .controlSize(.small)
                    Text(editor.status).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("columnSet.status")
                }
                .frame(width: 300)
            }
        }
        .onChange(of: editor.moved) { _, moved in
            if let moved { AccessibilityNotification.Announcement(moved).post() }
        }
        .alert("Delete the column set “\(editor.name)”?", isPresented: $isDeleting) {
            Button("Delete", role: .destructive) {
                editor.delete()
                sheet?.close()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The columns that are shown stay.")
        }
    }

    private func save() async throws {
        if let set = editor.save() { saved(set) }
    }

    private var list: some View {
        List(selection: $selection) {
            ForEach(editor.lines) { line in
                HStack(spacing: 6) {
                    Toggle(
                        line.title,
                        isOn: Binding {
                            line.isOn
                        } set: {
                            editor.set(line.column, on: $0)
                        }
                    )
                    .toggleStyle(.checkbox)
                    .disabled(line.isFixed)
                    Spacer(minLength: 0)
                    if let note = line.note {
                        Text(note).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .moveDisabled(!line.isOn)
                .tag(line.column)
                .accessibilityIdentifier("columnSet.\(line.column.rawValue)")
            }
            .onMove { from, to in
                guard let index = from.first else { return }
                editor.drop(editor.lines[index].column, before: to)
            }
        }
        .listStyle(.bordered)
        .frame(height: 250)
        // The space bar ticks the selected column, as in any list of checkboxes.
        .onKeyPress(.space) {
            guard let selection else { return .ignored }
            editor.set(selection, on: !editor.chosen.contains(selection))
            return .handled
        }
        .accessibilityLabel("Columns")
        .accessibilityIdentifier("columnSet.columns")
    }

    private func move(
        _ title: String, by step: Int, key: KeyEquivalent, sign: String
    ) -> some View {
        Button(title) { if let selection { editor.move(selection, by: step) } }
            .keyboardShortcut(key, modifiers: [.control, .command])
            .help("\(title) (\(sign))")
            .disabled(selection.map { !editor.canMove($0, by: step) } ?? true)
    }
}
