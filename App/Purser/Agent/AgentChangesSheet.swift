import AppKit
import PurserKit
import SwiftUI

/// Show What Changed: what the agent says it changed, and Purser's own record with how to undo it.
@MainActor
enum AgentChangesSheet {
    static func show(
        _ conversation: AgentConversation, _ model: AgentPaneModel, in window: NSWindow
    ) {
        let sheet = NSWindow()
        let close = { [weak sheet] in
            guard let sheet else { return }
            sheet.sheetParent?.endSheet(sheet)
        }
        sheet.contentViewController = NSHostingController(
            rootView: AgentChangesView(model: model, conversation: conversation, close: close))
        sheet.styleMask = [.titled, .resizable]
        // It has nothing to lose, so it must not hold up quitting or a restart.
        sheet.preventsApplicationTerminationWhenModal = false
        sheet.contentMinSize = NSSize(width: 480, height: 320)
        sheet.setContentSize(NSSize(width: 620, height: 460))
        window.frontSheet.beginSheet(sheet)
    }
}

struct AgentChangesView: View {
    let model: AgentPaneModel
    let conversation: AgentConversation
    let close: () -> Void

    private var name: String { model.store.name }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("What Changed").font(.headline).accessibilityAddTraits(.isHeader)
                    .sheetName("What Changed")
                if let changes = conversation.changes {
                    Text(model.store.record(of: changes).total)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            .accessibilityIdentifier("changes")
            Divider()
            HStack {
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .onExitCommand(perform: close)
        .environment(\.values, model.session.values)
    }

    @ViewBuilder private var content: some View {
        if let changes = conversation.changes {
            let record = model.store.record(of: changes)
            reported(record)
            recorded(record)
        } else if let problem = conversation.changesProblem {
            FailureView(words: problem)
        } else {
            Text("Loading changes…").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func reported(_ record: AgentRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("What \(name) reported").fontWeight(.semibold)
                .accessibilityAddTraits(.isHeader)
            if record.reports.isEmpty {
                Text("No changes reported.").foregroundStyle(.secondary)
            }
            ForEach(record.reports) { report in
                VStack(alignment: .leading, spacing: 1) {
                    if let reference = report.reference {
                        AgentLink(report.label) { open(reference) }
                    } else {
                        Text(report.label).foregroundStyle(.secondary)
                    }
                    if !report.note.isEmpty { Text(report.note).textSelection(.enabled) }
                }
            }
        }
    }

    @ViewBuilder private func recorded(_ record: AgentRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Purser’s record").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                Text("Everything \(name) changed while working on this")
                    .foregroundStyle(.secondary)
                if let overlap = record.overlap { Text(overlap).foregroundStyle(.secondary) }
                if record.changes.isEmpty {
                    Text("No changes recorded.").foregroundStyle(.secondary)
                }
            }
            if !record.changes.isEmpty { AgentChangesTable(changes: record.changes, open: open) }
        }
    }

    private func open(_ reference: AgentReference) {
        close()
        model.follow(reference, toHistory: true)
    }
}

/// Purser's record: a line for each field, under the row it belongs to.
private struct AgentChangesTable: View {
    let changes: [AgentRecord.Change]
    let open: (AgentReference) -> Void

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow {
                Text("Field")
                Text("Before")
                Text("After")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
            ForEach(changes) { change in
                Divider()
                heading(change).gridCellColumns(3)
                ForEach(change.fields) { field in
                    GridRow {
                        cell(field.name)
                        cell(field.before)
                        cell(field.after)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        "\(field.name): before \(field.before), after \(field.after)")
                }
                if let undo = change.undo {
                    Text(undo)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .gridCellColumns(3)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func cell(_ text: String) -> some View {
        Text(text)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func heading(_ change: AgentRecord.Change) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline) {
                if let transaction = change.transaction {
                    AgentLink(change.title) { open(transaction) }
                } else {
                    Text(change.title).fontWeight(.medium)
                }
                if change.isUnreported {
                    Text("not reported").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Text(change.time).font(.subheadline).foregroundStyle(.secondary)
            }
            if let id = change.rowID {
                Text(id).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .contain)
    }
}
