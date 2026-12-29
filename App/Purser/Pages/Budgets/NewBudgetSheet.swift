import AppKit
import PurserKit
import SwiftUI

/// A new budget: its name and first month, and what it starts from. The suggestions scroll while
/// the buttons, and what is wrong, stay in view.
struct NewBudgetSheet: View {
    @State var form: NewBudgetForm
    let names: PathNames
    let read: (_ lookback: Int) async throws -> BudgetSuggestions
    let save: (NewBudgetForm) async throws -> Void
    var close: () -> Void = {}
    /// Ends the typing in a field, so that its last characters count.
    var endEditing: () -> Void = {}

    @State private var state = FormState()
    @State private var unread: ErrorWords?
    @State private var attempt = 0
    @Environment(\.values) private var values

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Text("New Budget").font(.headline).accessibilityAddTraits(.isHeader)
                    .sheetName("New Budget")
                fields
            }
            .padding(EdgeInsets(top: 16, leading: 20, bottom: 12, trailing: 20))
            .disabled(state.isSaving)
            if form.start == .history {
                suggestions.disabled(state.isSaving)
            } else {
                Spacer(minLength: 0)
            }
            Divider()
            foot.padding(16)
        }
        .environment(\.formState, state)
        .task(id: "\(form.start.rawValue) \(form.lookback) \(attempt)") { await load() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("New Budget")
    }

    // MARK: What it is

    private var fields: some View {
        Form {
            FormRow("Name", field: "name") {
                TextField("Name", text: $form.name, prompt: Text("Household budget"))
                    .frame(width: 280)
                    .accessibilityIdentifier("newBudget.name")
                    .onChange(of: form.name) {
                        form.name = String(form.name.prefix(NewBudgetForm.nameLength))
                        state.changed("name", problem: nil)
                    }
            }
            FormRow("Starts", field: "starts") {
                MonthField(value: $form.month)
                FormHelp("Monthly lines have no budget before \(values.month(form.month)).")
            }
            FormRow("Start from", field: "start") {
                Picker("Start from", selection: $form.start) {
                    ForEach(NewBudgetForm.Start.allCases, id: \.self) { start in
                        Text(start.label).tag(start)
                            .disabled(start == .copy && form.budgets.isEmpty)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
            }
            switch form.start {
            case .history: history
            case .copy: copy
            case .blank:
                help("The budget starts with no lines; add categories once it exists.")
            }
            Toggle("Make it the active budget", isOn: $form.activates)
        }
        .formStyle(.columns)
    }

    @ViewBuilder private var history: some View {
        FormRow("Typical amounts from the last", field: "lookback") {
            Picker("Typical amounts from the last", selection: $form.lookback) {
                ForEach(NewBudgetForm.lookbacks, id: \.self) { Text("\($0) months").tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
        help(
            "Purser suggests a typical month for regular spending and a yearly amount for spending "
                + "that happens only a few times a year. Change any amount, or untick a category, "
                + "before creating the budget.")
    }

    @ViewBuilder private var copy: some View {
        FormRow("Budget", field: "copy") {
            Picker("Budget", selection: $form.copyFrom) {
                ForEach(form.budgets) { Text($0.name).tag(Optional($0.id)) }
            }
            .labelsHidden()
            .frame(maxWidth: 280, alignment: .leading)
        }
        help(
            "The copy starts when that budget does, so the two compare month for month; choose "
                + "another start month to begin later. Every line comes across with the amount it "
                + "has in the start month. The copy is a separate budget.")
    }

    private func help(_ words: String) -> some View {
        FormHelp(words).frame(maxWidth: 440, alignment: .leading)
    }

    // MARK: Suggestions

    private func load() async {
        guard form.start == .history, form.suggested == nil else { return }
        unread = nil
        do {
            form.take(try await read(form.lookback))
        } catch is CancellationError {
        } catch {
            unread = ErrorWords(error)
        }
    }

    @ViewBuilder private var suggestions: some View {
        if let suggested = form.suggested {
            if suggested.rows.isEmpty {
                message(BudgetSuggestions.nothing)
            } else {
                Text(form.suggestionWords)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .padding(EdgeInsets(top: 0, leading: 20, bottom: 6, trailing: 20))
                    .accessibilityIdentifier("newBudget.count")
                Divider()
                ScrollView { table(suggested.rows).padding(20) }
            }
        } else if let unread {
            HStack(alignment: .firstTextBaseline) {
                FailureView(words: unread)
                Button("Try Again") { attempt += 1 }
            }
            .padding(20)
            Spacer(minLength: 0)
        } else {
            ProgressView().controlSize(.small).accessibilityLabel("Loading")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func message(_ words: String) -> some View {
        Text(words).foregroundStyle(.secondary).multilineTextAlignment(.center)
            .frame(maxWidth: 400)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func table(_ rows: [BudgetSuggestions.Row]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
            GridRow {
                Text("Category")
                Text("Period")
                Text("Amount").gridColumnAlignment(.trailing)
                Text("Based on")
            }
            .font(.subheadline).foregroundStyle(.secondary)
            section("Spending", rows.filter { $0.kind == .expense })
            section("Income", rows.filter { $0.kind == .income })
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func section(_ title: String, _ rows: [BudgetSuggestions.Row]) -> some View
    {
        if !rows.isEmpty {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader).padding(.top, 6)
            ForEach(rows, content: suggestion)
        }
    }

    @ViewBuilder private func suggestion(_ row: BudgetSuggestions.Row) -> some View {
        let name = names.name(row.category)
        let isIncluded = form[row.category].isIncluded
        GridRow {
            Toggle(name, isOn: $form[row.category].isIncluded)
                .accessibilityLabel("Include \(name)")
                .padding(.leading, CGFloat(max(0, row.depth - 2)) * 16)
            Picker("Period for \(name)", selection: $form[row.category].period) {
                ForEach(BudgetPeriod.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            AmountFieldView(value: $form[row.category].amount, currency: BudgetWords.currency)
                .frame(width: 100)
                .environment(
                    \.formField, FormFieldName(id: row.category, label: "Amount for \(name)"))
            Text(row.basis(values))
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(isIncluded ? .primary : .secondary)
        if let problem = state.problem(in: row.category) { ProblemText(problem) }
    }

    // MARK: Saving

    private var foot: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let problem = state.problem(in: "lines") { ProblemText(problem) }
            if let failure = state.failure { FailureView(words: failure) }
            HStack {
                if state.isSaving {
                    ProgressView().controlSize(.small).accessibilityLabel("Saving")
                }
                Spacer()
                Button("Cancel", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                Button("Create Budget", action: submit)
                    .keyboardShortcut(.defaultAction)
                    // Without its suggestions it would be a blank budget, which nobody chose.
                    .disabled(form.start == .history && form.suggested == nil)
            }
            .disabled(state.isSaving)
        }
    }

    private func submit() {
        endEditing()
        Task {
            // The field that was being typed in has given its value by now.
            guard state.begin() else { return }
            do {
                if let problem = form.problem {
                    throw FieldProblem(problem.field, problem.sentence)
                }
                try await save(form)
                state.finish()
                close()
            } catch is CancellationError {
                state.finish()
            } catch {
                var field: String?
                if case PurserError.refused(status: 409, _, _, _, _) = error { field = "name" }
                let said = state.fail(error, field: field)
                AccessibilityNotification.Announcement(said).post()
            }
        }
    }

    /// Shows it on a window, as tall as the window allows.
    func present(in window: NSWindow, values: Values) {
        let sheet = NSWindow(
            contentRect: .zero, styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        sheet.isReleasedWhenClosed = false
        // A form left open must not hold up quitting or a restart.
        sheet.preventsApplicationTerminationWhenModal = false
        var content = self
        content.close = { [weak sheet] in
            guard let sheet else { return }
            sheet.sheetParent?.endSheet(sheet)
        }
        content.endEditing = { [weak sheet] in _ = sheet?.makeFirstResponder(nil) }
        let host = NSHostingController(rootView: content.environment(\.values, values))
        host.sizingOptions = []
        sheet.contentViewController = host
        sheet.title = "New Budget"
        sheet.contentMinSize = NSSize(width: 640, height: 420)
        let room = window.contentLayoutRect.height - 24
        sheet.setContentSize(NSSize(width: 700, height: min(760, max(460, room))))
        window.frontSheet.beginSheet(sheet)
    }
}

/// A month and its year: the system's date field without the day.
struct MonthField: NSViewRepresentable {
    @Binding var value: LedgerDay

    func makeCoordinator() -> Target { Target() }

    func makeNSView(context: Context) -> NSDatePicker {
        let values = context.environment.values
        let field = NSDatePicker()
        field.datePickerStyle = .textFieldAndStepper
        field.datePickerElements = .yearMonth
        // As in `DateField`: a day has no time zone.
        field.timeZone = .gmt
        field.calendar = values.calendar(.gmt)
        field.locale = values.locale
        field.dateValue = value.start
        field.target = context.coordinator
        field.action = #selector(Target.changed)
        field.setAccessibilityLabel("Starts")
        return field
    }

    func updateNSView(_ field: NSDatePicker, context: Context) {
        context.coordinator.change = { value = $0 }
        field.isEnabled = context.environment.isEnabled
        if LedgerDay(start: field.dateValue).monthStart != value { field.dateValue = value.start }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSDatePicker, context: Context)
        -> CGSize?
    { nsView.fittingSize }

    @MainActor final class Target: NSObject {
        var change: (LedgerDay) -> Void = { _ in }

        @objc func changed(_ field: NSDatePicker) {
            change(LedgerDay(start: field.dateValue).monthStart)
        }
    }
}
