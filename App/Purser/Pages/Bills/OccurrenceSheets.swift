import PurserKit
import SwiftUI

/// The balance of the card statement that a payment pays.
struct StatementSheet: View {
    @State var form: StatementForm
    let today: LedgerDay
    let currency: String
    let save: (APIRequest) async throws -> Void

    var body: some View {
        FormSheet(title: "Card Statement", action: "Save", save: submit) {
            FormRow("Statement balance (as printed)", field: "statement_balance") {
                AmountFieldView(value: $form.balance, currency: currency)
            }
            FormRow("Statement closing date", field: "statement_date") {
                OptionalDate(value: $form.closed, label: "Give the closing date", today: today)
            }
            FormRow("Minimum payment due (optional)", field: "minimum_due") {
                AmountFieldView(value: $form.minimumDue, currency: currency)
            }
        }
        .helpTopic(.bills)
    }

    private func submit() async throws {
        guard let request = form.request else {
            throw FieldProblem("statement_balance", "Enter the statement balance.")
        }
        try await save(request)
    }
}

/// How sure an occurrence's amount or date is, and what says so.
struct EvidenceSheet: View {
    @State var form: EvidenceForm
    let occurrence: Occurrence
    let today: LedgerDay
    let currency: String
    let save: (APIRequest) async throws -> Void
    @Environment(\.values) private var values

    var body: some View {
        FormSheet(title: "Update Evidence", action: "Save Evidence", save: submit) {
            FormRow("Dimension", field: "dimension") {
                Picker("Dimension", selection: $form.dimension) {
                    ForEach(EvidenceForm.Dimension.allCases, id: \.self) { Text($0.label) }
                }
                .labelsHidden()
                .fixedSize()
            }
            FormRow("Certainty", field: "state") {
                ChoicePicker("Certainty", .evidenceState, EvidenceForm.states, $form.state)
            }
            FormRow("Source", field: "source") {
                ChoicePicker("Source", .evidenceSource, EvidenceForm.sources, $form.source)
            }
            FormRow("As of", field: "as_of") {
                DateFieldView(value: $form.asOf, today: today)
            }
            FormRow("Evidence", field: "note") {
                TextField("Evidence", text: $form.note.limited(to: EvidenceForm.longestNote))
                    .formText(width: 260)
            }
            FormRow("Value (leave blank to keep current)", field: "value") {
                switch form.dimension {
                case .amount: AmountFieldView(value: $form.amount, currency: currency)
                case .date:
                    OptionalDate(value: $form.date, label: "Change the date", today: today)
                }
            }
            LabeledContent("") {
                Text(
                    "Only this dimension of this occurrence changes. Confirmation does not post "
                        + "a transaction."
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 280, alignment: .leading)
            }
        }
        .helpTopic(.bills)
    }

    private func submit() async throws {
        guard let request = form.request else {
            throw FieldProblem("note", "Enter what says so.")
        }
        try await save(request)
    }
}

/// A date that may be left out.
struct OptionalDate: View {
    @Binding var value: LedgerDay?
    let label: String
    let today: LedgerDay

    var body: some View {
        HStack {
            Toggle(
                label,
                isOn: Binding {
                    value != nil
                } set: {
                    value = $0 ? value ?? today : nil
                }
            )
            .labelsHidden()
            if let day = value {
                DateFieldView(
                    value: Binding {
                        day
                    } set: {
                        value = $0
                    }, today: today)
            }
        }
    }
}

/// A pop-up of the server's codes, in the web's words.
struct ChoicePicker: View {
    let label: String
    let kind: ChoiceKind
    let codes: [String]
    @Binding var code: String
    @Environment(\.values) private var values

    init(_ label: String, _ kind: ChoiceKind, _ codes: [String], _ code: Binding<String>) {
        self.label = label
        self.kind = kind
        self.codes = codes
        _code = code
    }

    var body: some View {
        Picker(label, selection: $code) {
            ForEach(codes, id: \.self) { Text(values.choice(kind, $0)) }
        }
        .labelsHidden()
        .fixedSize()
    }
}

/// What Space shows of a row.
struct BillsDetails: View {
    let title: String
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(lines, id: \.self) {
                Text($0).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: 360, alignment: .leading)
    }
}

extension Binding<String> {
    /// The server refuses a longer text.
    func limited(to length: Int) -> Binding<String> {
        Binding {
            wrappedValue
        } set: {
            wrappedValue = String($0.prefix(length))
        }
    }
}
