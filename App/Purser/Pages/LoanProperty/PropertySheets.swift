import AppKit
import PurserKit
import SwiftUI

/// What a property is, when it was acquired, and after how long its value is old.
struct PropertyDetailsSheet: View {
    let property: PropertyAccount
    let today: LedgerDay
    let writer: LoanPropertyWriter
    let window: NSWindow
    let say: (String) -> Void

    @State private var details: PropertyDetails
    @Environment(\.values) private var values

    init(
        property: PropertyAccount, today: LedgerDay, writer: LoanPropertyWriter, window: NSWindow,
        say: @escaping (String) -> Void
    ) {
        self.property = property
        self.today = today
        self.writer = writer
        self.window = window
        self.say = say
        _details = State(initialValue: PropertyDetails(property.asset))
    }

    var body: some View {
        FormSheet(title: "Details of \(property.name)", action: "Save Details", save: save) {
            Picker("Kind", selection: $details.kind) {
                ForEach(ChoiceKind.assetKind.words.map(\.code), id: \.self) { kind in
                    Text(values.choice(.assetKind, kind)).tag(kind)
                }
            }
            .accessibilityLabel("Kind")
            FormRow("Acquired", field: "acquired") {
                OptionalDateField(
                    label: "Acquired", day: $details.acquired, today: today, latest: today)
            }
            FormRow("Description (stored encrypted)", field: "description") {
                TextField(
                    "", text: $details.description.limited(to: PropertyDetails.longestDescription),
                    prompt: Text("Address, VIN, notes"), axis: .vertical
                )
                .lineLimit(1...4)
                .accessibilityLabel("Description (stored encrypted)")
            }
            FormRow("Remind after (days)", field: "reminder") {
                TextField("", text: $details.reminder.limited(to: 4), prompt: Text("35"))
                    .frame(width: 64)
                    .accessibilityLabel("Remind after (days)")
            }
            HelpText(PropertyDetails.help)
        }
        .frame(width: 500)
        .accessibilityIdentifier("property.details")
    }

    private func save() async throws {
        if let problem = details.problem { throw FieldProblem(problem.field, problem.message) }
        try await UndoableWrite.irreversibly(in: window) {
            try await writer.save(details)
            say("Details saved.")
        }
    }
}

/// Sells a property or writes it off, once what that does has been read.
struct DisposalSheet: View {
    let property: PropertyAccount
    let today: LedgerDay
    @State var model: DisposalModel
    let window: NSWindow
    let say: (String) -> Void
    @Environment(\.values) private var values

    var body: some View {
        FormSheet(
            title: "Sell or Dispose of \(property.name)", action: "Confirm and Close",
            isReady: { !$0.hasTypedProblem && model.preview != nil },
            // It cannot be taken back, so Return only asks for the preview.
            returnKey: .none, role: .destructive, save: confirm
        ) {
            Text(Disposal.lead).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            FormRow("Sold or disposed of on", field: "day") {
                DateFieldView(value: $model.disposal.day, today: today, latest: today)
            }
            FormRow("Note (optional)", field: "note") {
                TextField(
                    "", text: $model.disposal.note.limited(to: ValueRecord.longestNote),
                    prompt: Text("Sold")
                )
                .accessibilityLabel("Note (optional)")
            }
            DisposalPreview(property: property, model: model)
        }
        .frame(width: 520)
        .accessibilityIdentifier("property.dispose")
    }

    private func confirm() async throws {
        try await UndoableWrite.irreversibly(in: window) {
            guard let done = try await model.confirm() else { throw CancellationError() }
            say(done.result(currency: property.currency, values))
        }
    }
}

/// Asks the server what the disposal does, and says it.
private struct DisposalPreview: View {
    let property: PropertyAccount
    let model: DisposalModel
    @Environment(\.formSubmit) private var submit
    @Environment(\.values) private var values

    private var words: (lines: [String], warning: String?)? {
        model.preview?.preview(balance: property.balance, currency: property.currency, values)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button("Preview") { submit?(closes: false) { try await model.ask() } }
                .keyboardShortcut(.defaultAction)
                .disabled(model.preview != nil)
            if let words {
                ForEach(words.lines, id: \.self) { Text($0).monospacedDigit() }
                if let warning = words.warning {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.readableOrange)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("property.dispose.preview")
        .onChange(of: model.preview) {
            guard let words else { return }
            let said = words.lines + [words.warning].compactMap(\.self)
            AccessibilityNotification.Announcement(said.joined(separator: " ")).post()
        }
    }
}
