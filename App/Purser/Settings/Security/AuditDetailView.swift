import PurserKit
import SwiftUI

/// Under the audit log's table: all about the selected entry.
struct AuditDetailView: View {
    let selection: PaneSelection<AuditEntry>
    let model: AuditModel
    let showRelated: (String) -> Void

    @Environment(\.values) private var values

    var body: some View {
        if let entry = selection.row {
            ScrollView {
                content(
                    entry,
                    AuditLine(entry, accountNames: model.accountNames, values: values),
                    AuditDetails(entry, accountNames: model.accountNames, values: values)
                )
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Another entry starts at its top.
            .id(entry.id)
            .accessibilityIdentifier("audit.detail")
        } else {
            Text("Select an entry to see its details.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func content(
        _ entry: AuditEntry, _ line: AuditLine, _ details: AuditDetails
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: line.what).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if let request = entry.request, request != model.filter.request {
                    Button("View Related Activity") { showRelated(request) }
                        .accessibilityIdentifier("audit.related")
                }
                if entry.isIntegration {
                    Button("Manage Integration Access") { SettingsRegistry.open("agents", nil) }
                }
            }
            if !details.changes.isEmpty { changes(details.changes) }
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 8) {
                ForEach(details.sections) { section in
                    GridRow {
                        Text(verbatim: section.title)
                            .foregroundStyle(.secondary)
                            .gridColumnAlignment(.trailing)
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(section.lines, id: \.self) { text($0) }
                        }
                    }
                }
            }
            FoldOut("Technical Details") {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(details.technical, id: \.self) { text($0) }
                    if !details.recorded.isEmpty {
                        text(details.recorded).monospaced()
                    }
                }
                .font(.subheadline)
                .padding(.top, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func changes(_ changes: [AuditChange]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 4) {
            GridRow {
                Text("Recorded changes")
                Text("Before")
                Text("After")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            ForEach(changes) { change in
                GridRow {
                    text(change.field)
                    text(change.before)
                    text(change.after)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    Text(
                        verbatim: "\(change.field), before \(change.before), after \(change.after)"
                    ))
            }
        }
    }

    private func text(_ text: String) -> some View {
        Text(verbatim: text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}
