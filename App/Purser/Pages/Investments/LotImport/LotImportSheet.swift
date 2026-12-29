import AppKit
import PurserKit
import SwiftUI
import UniformTypeIdentifiers

/// Import Lots: a broker's file of lots, what the server says it would do, and the import of exactly
/// that. No key imports: Return belongs to the fields, and the button is pressed.
struct LotImportSheet: View {
    @State var model: LotImportModel
    let session: AppSession
    @State private var isDropTarget = false
    @Environment(\.sheet) private var sheet

    static func open(
        account: String, symbol: String? = nil, session: AppSession, in window: NSWindow
    ) {
        guard let model = LotImportModel(account: account, symbol: symbol, session: session) else {
            return
        }
        present(model, session: session, in: window)
    }

    static func present(_ model: LotImportModel, session: AppSession, in window: NSWindow) {
        // A step from before the import could take back a part of it. Also when this sheet has
        // closed by then.
        model.mayHaveWritten = { UndoableWrite.clearEveryWindow() }
        LotImportSheet(model: model, session: session)
            .environment(\.values, session.values)
            .present(in: window)
            .contentView?.setAccessibilityLabel("Import Lots")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Import Lots").font(.headline).accessibilityAddTraits(.isHeader)
                    .sheetName("Import Lots")
                Text(model.accountName).foregroundStyle(.secondary)
            }
            if model.outcome == nil {
                Form { options }.formStyle(.columns).disabled(model.isLocked)
                result
            }
            if let outcome = model.outcome {
                Label(outcome, systemImage: "checkmark.circle")
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("lots.outcome")
            }
            buttons
        }
        .padding(20)
        .frame(width: 620)
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(4).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { files, _ in
            guard files.count == 1, files[0].isFileURL, !model.isLocked else { return false }
            model.choose(files[0])
            return true
        } isTargeted: {
            isDropTarget = $0 && !model.isLocked
        }
        .onChange(of: said) { _, said in
            if let said { AccessibilityNotification.Announcement(said).post() }
        }
    }

    /// The last thing that happened, for VoiceOver.
    private var said: String? {
        model.outcome ?? model.notice ?? model.problemWords ?? model.status
    }

    // MARK: The file and how it is read

    @ViewBuilder private var options: some View {
        LabeledContent("File") {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Button("Choose File…", action: chooseFile).accessibilityIdentifier("lots.file")
                Text(model.fileName ?? "A CSV of lots from your broker, or drop one here")
                    .foregroundStyle(model.fileName == nil ? .secondary : .primary)
                    .lineLimit(1).truncationMode(.middle)
            }
        }
        LabeledContent("Dates") {
            Picker("Dates", selection: $model.dates) {
                ForEach(LotDateOrder.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("lots.dates")
        }
        if let today = session.today, let day = model.asOf {
            FormRow("As of", field: "asOf") {
                DateFieldView(
                    value: Binding {
                        day
                    } set: {
                        model.choose(asOf: $0)
                    }, today: today, latest: today
                )
                .fixedSize()
                .accessibilityIdentifier("lots.asOf")
            }
        }
        Toggle("Some lots only", isOn: $model.isPartial)
            .help("Lots that are not in the file stay as they are.")
            .accessibilityIdentifier("lots.partial")
    }

    private func chooseFile() {
        guard let window = sheet?.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.message = "Choose a CSV of the lots in \(model.accountName)."
        panel.prompt = "Choose"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [model] answer in
            if answer == .OK, let url = panel.url { model.choose(url) }
        }
    }

    // MARK: What the server says of it

    @ViewBuilder private var result: some View {
        if let notice = model.notice {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if model.isChecking {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                }
                Text(notice).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("lots.notice")
                if model.canCheckAgain {
                    Button("Check Again", action: model.checkAgain).controlSize(.small)
                }
            }
        }
        if let problem = model.problemWords { ProblemText(problem) }
        if model.showsColumns || model.needsOnlySymbol {
            LotColumnsView(model: model).disabled(model.isLocked)
        } else {
            if let status = model.status {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if model.isReading {
                        ProgressView().controlSize(.small).accessibilityHidden(true)
                    }
                    Text(status).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("lots.status")
                    if model.canChangeColumns {
                        Button("Change Columns", action: model.changeColumns).controlSize(.small)
                    }
                }
            }
            if !model.rows.isEmpty {
                LotPlanView(rows: model.rows).opacity(model.isReading ? 0.45 : 1)
            }
            ForEach(model.notes, id: \.self) { note in
                Text(note).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    private var buttons: some View {
        HStack {
            HelpButton(topic: .investments)
            if model.isImporting {
                ProgressView().controlSize(.small).accessibilityLabel("Importing")
            }
            Spacer()
            if model.outcome != nil {
                Button("Done") { sheet?.close() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("lots.done")
            } else {
                Button(model.isChecking ? "Close" : "Cancel", role: .cancel) { sheet?.close() }
                    .keyboardShortcut(.cancelAction)
                    // An import that is on its way cannot be called back.
                    .disabled(model.isImporting)
                // Prominent, for it is what the sheet is for, and without a key: Return may be the
                // end of a field, and an import cannot be taken back.
                Button(model.importTitle ?? "Import", action: model.importNow)
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canImport)
                    .accessibilityIdentifier("lots.import")
            }
        }
    }
}

/// Which column of the file holds what, and one symbol where no column has it.
private struct LotColumnsView: View {
    @Bindable var model: LotImportModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.showsColumns {
                Text(model.columnsWords).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("lots.columns")
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 6)
                {
                    let fields = LotField.allCases
                    ForEach(0..<(fields.count + 1) / 2, id: \.self) { row in
                        GridRow {
                            ForEach(
                                fields[(row * 2)..<min(row * 2 + 2, fields.count)], id: \.self,
                                content: field)
                        }
                    }
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if model.asksForSymbol {
                    Text("One symbol for the file").accessibilityHidden(true)
                    TextField(
                        "One symbol for the file", text: $model.symbol, prompt: Text(verbatim: "")
                    )
                    .labelsHidden()
                    // With an empty prompt its title is not its name on macOS 26.
                    .accessibilityLabel("One symbol for the file")
                    .frame(width: 110)
                    // Reads the file again and writes nothing.
                    .onSubmit(model.previewWithChoices)
                    .accessibilityIdentifier("lots.symbol")
                }
                Button("Preview", action: model.previewWithChoices)
                    .disabled(!model.canPreview)
                    .accessibilityIdentifier("lots.preview")
            }
        }
    }

    @ViewBuilder private func field(_ field: LotField) -> some View {
        Text(field.title).gridColumnAlignment(.trailing).accessibilityHidden(true)
        Picker(
            field.title,
            selection: Binding {
                model.chosen[field]
            } set: {
                model.choose($0, for: field)
            }
        ) {
            if model.offersNone(for: field) {
                Text("None").tag(String?.none)
                Divider()
            }
            ForEach(model.fileColumns, id: \.self) { Text($0).tag(String?.some($0)) }
        }
        .labelsHidden()
        .frame(width: 180, alignment: .leading)
        .padding(.trailing, 10)
        .accessibilityIdentifier("lots.column.\(field.rawValue)")
    }
}

/// The server's preview, a line for each holding. A refused one opens to its reasons, which are
/// sentences and so have the whole width.
private struct LotPlanView: View {
    let rows: [TaxRow<LotPlanColumn>]
    /// The reasons are what is to be read, so they are there until the person folds them.
    @State private var closed: Set<String> = []
    @State private var height: CGFloat = 0

    private static let figures: [LotPlanColumn] = [
        .added, .closed, .updated, .unchanged, .refused,
    ]
    /// With this the sheet fits in the smallest window.
    private static let most: CGFloat = 200

    var body: some View {
        ScrollView {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 6) {
                GridRow {
                    Text(LotPlanColumn.holding.title)
                    ForEach(Self.figures, id: \.self) {
                        Text($0.title).gridColumnAlignment(.trailing)
                    }
                }
                .font(.subheadline).foregroundStyle(.secondary)
                .accessibilityHidden(true)
                Divider()
                ForEach(rows) { row in
                    line(row)
                    if let reasons = row.children, !closed.contains(row.id) {
                        ForEach(reasons) { reason in
                            Text(reason.cells[.holding]?.text ?? "")
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                                .padding(.leading, 20)
                                .gridCellColumns(Self.figures.count + 1)
                                .accessibilityIdentifier("lots.reason")
                        }
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                height = $0
            }
        }
        .frame(height: min(max(height, 60), Self.most))
        .overlay {
            RoundedRectangle(cornerRadius: 5).strokeBorder(Color(nsColor: .separatorColor))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Preview")
        .accessibilityIdentifier("lots.plan")
    }

    private func line(_ row: TaxRow<LotPlanColumn>) -> some View {
        GridRow {
            HStack(spacing: 4) {
                if row.children != nil {
                    let isOpen = !closed.contains(row.id)
                    Button {
                        if isOpen { closed.insert(row.id) } else { closed.remove(row.id) }
                    } label: {
                        Image(systemName: "chevron.right")
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                            .frame(width: 16)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        "\(isOpen ? "Hide" : "Show") why \(name(row)) is refused")
                } else {
                    Color.clear.frame(width: 16, height: 1).accessibilityHidden(true)
                }
                Text(name(row))
                    .accessibilityLabel(
                        row.spoken(
                            ([.holding] + Self.figures).map { ($0, $0.title) }))
            }
            ForEach(Self.figures, id: \.self) { column in
                let cell = row.cells[column]
                Text(cell?.text ?? "").monospacedDigit()
                    .foregroundStyle((cell?.tone ?? .plain).wordColor)
                    .accessibilityHidden(true)
            }
        }
    }

    private func name(_ row: TaxRow<LotPlanColumn>) -> String { row.cells[.holding]?.text ?? "" }
}
