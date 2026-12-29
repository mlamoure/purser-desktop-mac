import PurserKit
import SwiftUI

/// The File step: choosing, dropping or pasting, and what stands in the way of reading.
struct ImportFileStep: View {
    let flow: ImportFlow
    let isDropTarget: Bool
    let choose: () -> Void
    let paste: () -> Void

    var body: some View {
        ImportScroll {
            if flow.isReading {
                ImportWait(
                    title: "Reading the file…",
                    text: flow.isQuicken ? "A large Quicken file can take a minute or more." : nil)
                Button("Cancel", role: .cancel) { flow.reset() }.keyboardShortcut(.cancelAction)
            } else if let problem = flow.problem {
                ImportNotice(
                    tone: .failure, title: problem.title, text: problem.advice,
                    detail: problem.detail)
            } else if let columns = flow.unknownColumns {
                ImportColumns(flow: flow, columns: columns)
            } else {
                start
            }
        }
    }

    @ViewBuilder private var start: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.and.arrow.down")
                .font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("Drop a file here, or choose one").font(.headline)
            Text("A Quicken for Mac data file, a QIF file, or a CSV export from your bank or card")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Choose File…", action: choose).keyboardShortcut(.defaultAction)
                Button("Paste Text…", action: paste)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(
                    isDropTarget ? Color.accentColor : Color(nsColor: .separatorColor),
                    lineWidth: isDropTarget ? 3 : 1)
        }
        Text(ImportWords.safeAgain).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        ImportDisclosure(title: ImportWords.quickenQuestion) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(ImportWords.quickenSteps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(index + 1).").monospacedDigit()
                        Text(step).fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
                Text(ImportWords.quickenNote).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Which column of a CSV file holds what, for a layout the server does not know.
private struct ImportColumns: View {
    let flow: ImportFlow
    let columns: [String]
    @State private var chosen: [String: String]

    init(flow: ImportFlow, columns: [String]) {
        self.flow = flow
        self.columns = columns
        _chosen = State(initialValue: flow.columns.filter { columns.contains($0.value) })
    }

    var body: some View {
        ImportNotice(
            tone: .warning, title: "Unrecognized CSV layout",
            text: "Tell Purser which column is which; date, amount, and payee are required.")
        Form {
            ForEach(ImportWords.columns, id: \.field) { field, isRequired in
                let name =
                    field.prefix(1).uppercased() + field.dropFirst()
                    + (isRequired ? " (required)" : "")
                Picker(
                    name,
                    selection: Binding {
                        chosen[field] ?? ""
                    } set: {
                        chosen[field] = $0.isEmpty ? nil : $0
                    }
                ) {
                    Text("None").tag("")
                    Divider()
                    ForEach(columns, id: \.self) { Text($0).tag($0) }
                }
                .accessibilityLabel(name)
                .frame(maxWidth: 360)
            }
        }
        Button("Use These Columns") { flow.use(columns: chosen) }
            .keyboardShortcut(.defaultAction)
            .disabled(ImportWords.columns.contains { $0.isRequired && chosen[$0.field] == nil })
    }
}

/// The sheet of Paste Text….
struct ImportPasteSheet: View {
    let use: (String) -> Void
    @State private var text = ""
    @Environment(\.sheet) private var sheet

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("QIF or CSV text").font(.headline).accessibilityAddTraits(.isHeader)
            TextEditor(text: $text)
                .font(.body.monospaced())
                .autocorrectionDisabled()
                .frame(width: 460, height: 220)
                .border(Color(nsColor: .separatorColor))
                .accessibilityLabel("QIF or CSV text")
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { sheet?.close() }.keyboardShortcut(.cancelAction)
                // Return is a new line in the text, so the button has ⌘Return too.
                Button("Use This Text") {
                    let text = text
                    sheet?.close()
                    use(text)
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(text.allSatisfy(\.isWhitespace))
            }
        }
        .padding(20)
    }
}
