import AppKit
import PurserKit
import SwiftUI

/// What a loan's contract says, with the changes of its rate. The groups are the web's, in two
/// columns so that the sheet fits a small window.
struct LoanTermsSheet: View {
    let name: String
    let currency: String
    let categories: InterestCategories
    let today: LedgerDay
    let writer: LoanPropertyWriter
    let window: NSWindow

    /// As they are on the server: a change of the rate is saved at once, whatever else is typed.
    @State private var terms: LoanTerms?
    @State private var draft: LoanTermsDraft
    @Environment(\.values) private var values

    init(
        terms: LoanTerms?, name: String, currency: String, categories: InterestCategories,
        today: LedgerDay, values: Values, writer: LoanPropertyWriter, window: NSWindow
    ) {
        self.name = name
        self.currency = currency
        self.categories = categories
        self.today = today
        self.writer = writer
        self.window = window
        _terms = State(initialValue: terms)
        _draft = State(initialValue: LoanTermsDraft(terms, today: today, values: values))
    }

    var body: some View {
        FormSheet(
            title: "Loan Terms of \(name)", action: "Save Terms", mostHeight: room, save: save
        ) {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 16) {
                    group("The loan") { loan }
                    if draft.isAdjustable { group("Special periods") { special } }
                }
                VStack(alignment: .leading, spacing: 16) {
                    group("Interest") { interest }
                    LoanRatesList(
                        rates: terms?.rates ?? [], isSaved: terms != nil, currency: currency,
                        edit: edit, delete: deleteRate)
                    // Where there is room, so that the sheet stays short.
                    if draft.isAdjustable {
                        group("Adjustable settings") { adjustable }
                    } else {
                        group("Special periods") { special }
                    }
                    if terms != nil { DeleteTermsButton(delete: delete, window: window) }
                }
            }
        }
        .frame(width: 820)
        .accessibilityIdentifier("loan.terms")
    }

    /// What the window has for the fields: under its toolbar, less the title, the buttons and a
    /// sentence on what went wrong.
    private var room: CGFloat { max(240, window.contentLayoutRect.height - 148) }

    private func group(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                .sheetName(title)
            Form { content() }.formStyle(.columns)
        }
        .frame(width: 376, alignment: .leading)
    }

    // MARK: Fields

    @ViewBuilder private var loan: some View {
        picker(
            "Kind", .loanKind,
            Binding {
                draft.kind
            } set: {
                draft.choose(kind: $0)
            })
        FormRow("Original amount", field: "amount") {
            AmountFieldView(value: $draft.amount, currency: currency)
        }
        FormRow("Started", field: "started") { DateFieldView(value: $draft.started, today: today) }
        FormRow("Term (months)", field: "term") { text("Term (months)", $draft.term) }
        FormRow("First payment", field: "firstPayment") {
            date("First payment", $draft.firstPayment, start: draft.started)
        }
        picker("Payments", .paymentFrequency, $draft.frequency)
        FormRow("Principal and interest", field: "payment") {
            AmountFieldView(value: $draft.payment, currency: currency, prompt: workedOut)
        }
        HelpText("Worked out from the terms. Type your lender’s figure to use it instead.")
        FormRow("Interest category", field: "category") {
            HStack {
                CategoryFieldView(
                    value: Binding {
                        categories.path(of: draft.interestCategory)
                    } set: {
                        draft.interestCategory = categories.number(of: $0)
                    }, list: categories.list,
                    // One that is no expense category any more keeps its place until it is changed.
                    prompt: draft.interestCategory == nil ? "None" : "Current category")
                Button("Clear") { draft.interestCategory = nil }
                    .disabled(draft.interestCategory == nil)
                    .accessibilityLabel("Clear Interest Category")
            }
        }
        HelpText("Pick a category used only for this loan’s interest.")
    }

    private var workedOut: String? {
        terms.map { values.editable($0.workedOutPayment, currency: currency) }
    }

    @ViewBuilder private var special: some View {
        FormRow("Interest only until", field: "interestOnly") {
            date("Interest only until", $draft.interestOnlyUntil)
        }
        FormRow("Balloon payment due", field: "balloon") {
            date("Balloon payment due", $draft.balloon)
        }
        HelpText(
            "Mortgage insurance and escrow are lines on the payment schedule, like any other part "
                + "of the payment. The terms do not track them.")
    }

    @ViewBuilder private var interest: some View {
        picker(
            "How interest is charged", .interestMethod,
            Binding {
                draft.method
            } set: {
                draft.choose(method: $0)
            })
        Picker("Rate", selection: $draft.isAdjustable) {
            Text(values.choice(.rateType, "fixed")).tag(false)
            Text(values.choice(.rateType, "adjustable")).tag(true)
        }
        .accessibilityLabel("Rate")
        percent("Original annual rate (%)", $draft.rate, "rate")
    }

    @ViewBuilder private var adjustable: some View {
        FormRow("Index", field: "index") { text("Index", $draft.index, width: 160) }
        FormRow("Margin (%)", field: "margin") {
            HStack(spacing: 6) {
                text("Margin (%)", $draft.margin)
                cap("Floor (%)", "Floor (%)", $draft.floor)
            }
        }
        FormRow("First change", field: "firstChange") {
            DateFieldView(value: $draft.firstChange, today: today)
        }
        FormRow("Then every (months)", field: "everyMonths") {
            text("Then every (months)", $draft.everyMonths)
        }
        FormRow("Caps (%)", field: "caps") {
            HStack(spacing: 6) {
                cap("First", "First cap (%)", $draft.firstCap)
                cap("Each", "Each cap (%)", $draft.eachCap)
                cap("Lifetime", "Lifetime cap (%)", $draft.lifetimeCap)
            }
        }
    }

    private func picker(_ label: String, _ kind: ChoiceKind, _ value: Binding<String>) -> some View
    {
        Picker(label, selection: value) {
            ForEach(kind.words.map(\.code), id: \.self) { code in
                Text(values.choice(kind, code)).tag(code)
            }
        }
        .accessibilityLabel(label)
    }

    private func text(_ label: String, _ value: Binding<String>, width: Double = 80) -> some View {
        TextField("", text: value).frame(width: width).accessibilityLabel(label)
    }

    private func percent(_ label: String, _ value: Binding<String>, _ field: String) -> some View {
        FormRow(label, field: field) { text(label, value) }
    }

    /// A second field in a row, with its word before it.
    private func cap(_ word: String, _ label: String, _ value: Binding<String>) -> some View {
        HStack(spacing: 4) {
            Text(word).font(.subheadline).foregroundStyle(.secondary).fixedSize()
                .accessibilityHidden(true)
            text(label, value, width: 40)
        }
    }

    private func date(
        _ label: String, _ day: Binding<LedgerDay?>, start: LedgerDay? = nil
    ) -> some View {
        OptionalDateField(label: label, day: day, today: today, start: start)
    }

    // MARK: Saving

    private func save() async throws {
        if let problem = draft.problem(values) {
            throw FieldProblem(problem.field, problem.message)
        }
        try await UndoableWrite.irreversibly(in: window) {
            try await writer.save(draft, values: values)
        }
    }

    private func delete() async throws {
        try await UndoableWrite.irreversibly(in: window) { try await writer.deleteTerms() }
    }

    /// Nil adds one.
    private func edit(_ rate: LoanTerms.Rate?) {
        LoanRateSheet(
            draft: rate.map { LoanRateDraft($0, values: values) } ?? LoanRateDraft(today: today),
            currency: currency, today: today
        ) { draft in
            try await UndoableWrite.irreversibly(in: window) {
                try await writer.save(draft, values: values)
            }
            await readAgain()
        }
        .environment(\.values, values)
        .present(in: window)
    }

    private func deleteRate(_ rate: LoanTerms.Rate) {
        Task {
            let isSure = await Alerts.confirm(
                "Delete the rate change from \(values.day(rate.from))?", detail: nil,
                action: "Delete Rate Change", undoable: false, in: window)
            guard isSure else { return }
            do {
                try await UndoableWrite.irreversibly(in: window) {
                    try await writer.deleteRate(from: rate.from)
                }
                await readAgain()
            } catch { Alerts.show(error, title: "The rate change was not deleted.", in: window) }
        }
    }

    /// The change is saved; a list that cannot be read anew stays as it was.
    private func readAgain() async {
        if let now = try? await writer.terms() { terms = now }
    }
}

private struct DeleteTermsButton: View {
    let delete: () async throws -> Void
    let window: NSWindow
    @Environment(\.formSubmit) private var submit

    var body: some View {
        Button("Delete Terms…", role: .destructive) {
            Task {
                let isSure = await Alerts.confirm(
                    "Delete these loan terms and rate changes?", detail: nil,
                    action: "Delete Terms", undoable: false, in: window)
                if isSure { submit?(closes: true, delete) }
            }
        }
    }
}

/// The original rate and every change of it.
private struct LoanRatesList: View {
    let rates: [LoanTerms.Rate]
    let isSaved: Bool
    let currency: String
    let edit: (LoanTerms.Rate?) -> Void
    let delete: (LoanTerms.Rate) -> Void
    @Environment(\.values) private var values

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Rate periods").font(.headline).accessibilityAddTraits(.isHeader)
            if !rates.isEmpty {
                // Many changes scroll by themselves and leave the sheet its size.
                ScrollView { list }
                    .frame(maxHeight: min(CGFloat(rates.count) * 40, 120))
                    .fixedSize(horizontal: false, vertical: rates.count < 4)
            }
            Button("Add Rate Change…") { edit(nil) }.disabled(!isSaved)
            if !isSaved { HelpText("Save terms before adding rate changes.") }
        }
        .frame(width: 376, alignment: .leading)
    }

    private var list: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 6) {
            ForEach(rates) { rate in
                GridRow {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("From \(values.day(rate.from))")
                        if let note = rate.note {
                            Text(note).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Text(values.annualRate(rate.rate)).monospacedDigit().fontWeight(.medium)
                        .gridColumnAlignment(.trailing)
                    Text(rate.payment.map { values.money($0, currency: currency) } ?? "")
                        .monospacedDigit().gridColumnAlignment(.trailing)
                    if rate.from == rates.first?.from {
                        // The original rate is a field of the terms.
                        Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                    } else {
                        HStack(spacing: 6) {
                            Button("Edit…") { edit(rate) }
                                .accessibilityLabel("Edit rate from \(values.day(rate.from))")
                            Button("Delete…") { delete(rate) }
                                .accessibilityLabel("Delete rate from \(values.day(rate.from))")
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rate periods")
    }
}

/// A change of the rate, from a day on.
private struct LoanRateSheet: View {
    @State var draft: LoanRateDraft
    let currency: String
    let today: LedgerDay
    let save: (LoanRateDraft) async throws -> Void
    @Environment(\.values) private var values

    var body: some View {
        FormSheet(
            title: draft.isNew ? "New Rate Change" : "Rate Change", action: "Save Rate Change",
            save: {
                if let problem = draft.problem(values) {
                    throw FieldProblem(problem.field, problem.message)
                }
                try await save(draft)
            }
        ) {
            FormRow("Effective on", field: "from") {
                if draft.isNew {
                    DateFieldView(value: $draft.from, today: today)
                } else {
                    Text(values.day(draft.from))
                }
            }
            FormRow("New annual rate (%)", field: "newRate") {
                TextField("", text: $draft.rate).frame(width: 80)
                    .accessibilityLabel("New annual rate (%)")
            }
            FormRow("New principal and interest", field: "payment") {
                AmountFieldView(value: $draft.payment, currency: currency)
            }
            FormRow("Note", field: "note") {
                TextField("", text: $draft.note.limited(to: ValueRecord.longestNote))
                    .accessibilityLabel("Note")
            }
        }
        .frame(width: 440)
        .accessibilityIdentifier("loan.rate")
    }
}
