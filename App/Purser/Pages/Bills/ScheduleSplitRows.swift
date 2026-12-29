import PurserKit
import SwiftUI

/// The lines that the matched bank transaction is split into.
struct ScheduleSplitRows: View {
    @Binding var form: ScheduleForm
    let categories: [ScheduleSheet.Account]
    let client: PurserClient?
    @State private var isPicking = false
    @Environment(\.values) private var values

    var body: some View {
        if form.split.isEmpty {
            LabeledContent("Split") {
                Button("Split…") { form.split.start() }
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("Split").font(.headline).accessibilityAddTraits(.isHeader)
                FormHelp("When the bank transaction is matched, it is split into these lines.")
                if form.split.lines.contains(where: \.fromLoanTerms) {
                    FormHelp(
                        "Mark the loan account and its interest category. Their amounts set the "
                            + "payment toward the loan. Purser calculates the split when the "
                            + "occurrence enters.")
                }
            }
            ForEach(Array(form.split.lines.enumerated()), id: \.element.id) { place, line in
                SplitLineRow(
                    form: $form, line: line, number: place + 1, categories: categories)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button("Add a Line") { form.split.add() }
                    Button("Use a Transaction's Split…") { isPicking = true }
                        .popover(isPresented: $isPicking) {
                            SplitPicker(form: form, client: client) {
                                form.split.use($0)
                                isPicking = false
                            }
                        }
                    Button("Remove Split") { form.split.removeAll() }
                }
                FormHelp(
                    values.total(
                        of: form.split, expecting: form.amount,
                        isEstimated: form.amountType == "estimated", currency: form.currency)
                )
                .accessibilityIdentifier("schedule.total")
                if let problem = form.split.problem { ProblemText(problem) }
            }
            FormRow("When the amount differs", field: "on_difference") {
                Explained(help: help) {
                    ChoicePicker(
                        "When the amount differs", .onDifference, ScheduleForm.differences,
                        $form.split.onDifference)
                }
            }
            if form.split.onDifference == "category" {
                FormRow("Category for the difference", field: "difference_target") {
                    CategoryFieldView(
                        value: $form.split.differenceCategory,
                        list: form.categories(
                            categories, amount: form.amount, transfers: false))
                }
            }
        }
    }

    private var help: String? {
        switch form.split.onDifference {
        case "line":
            "The largest category line in the transaction's direction takes the difference when "
                + "you leave every line unmarked."
        case "ask":
            "Nothing is split on its own when the amount differs: you get a card with these "
                + "lines and the difference, to accept or edit."
        default: nil
        }
    }
}

private struct SplitLineRow: View {
    @Binding var form: ScheduleForm
    let line: ScheduleSplit.Line
    let number: Int
    let categories: [ScheduleSheet.Account]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                CategoryFieldView(
                    value: bind(\.category),
                    list: form.categories(categories, amount: line.amount)
                )
                .environment(\.formField, name("category", "category or account"))
                AmountFieldView(value: bind(\.amount), currency: form.currency)
                    .environment(\.formField, name("amount", "amount"))
                TextField("", text: bind(\.memo).limited(to: 500), prompt: Text("Memo"))
                    .labelsHidden()
                    .accessibilityLabel("Line \(number) memo")
                Button("Remove line \(number)", systemImage: "minus.circle") {
                    form.split.remove(line.id)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Remove line \(number)")
            }
            HStack(spacing: 16) {
                if form.offersLoanTerms(line) {
                    Toggle("From the loan's terms", isOn: bind(\.fromLoanTerms))
                        .accessibilityLabel("Line \(number) from the loan's terms")
                }
                if form.split.onDifference == "line", let category = line.category,
                    !category.isEmpty, !category.hasPrefix("[")
                {
                    Toggle(
                        "Takes the difference",
                        isOn: Binding {
                            line.takesDifference
                        } set: {
                            form.split.mark(line.id, takesDifference: $0)
                        }
                    )
                    .accessibilityLabel("Line \(number) takes the difference")
                }
            }
            .toggleStyle(.checkbox)
            .font(.subheadline)
        }
    }

    private func name(_ field: String, _ label: String) -> FormFieldName {
        FormFieldName(id: "line.\(line.id).\(field)", label: "Line \(number) \(label)")
    }

    /// The line may be gone while its view still is there.
    private func bind<T>(_ path: WritableKeyPath<ScheduleSplit.Line, T>) -> Binding<T> {
        Binding {
            (form.split[line.id] ?? line)[keyPath: path]
        } set: {
            form.split[line.id]?[keyPath: path] = $0
        }
    }
}

/// The recent splits on the account, to copy one.
private struct SplitPicker: View {
    let form: ScheduleForm
    let client: PurserClient?
    let use: ([ScheduleSplit.Line]) -> Void
    @State private var found: [SplitTransaction]?
    @State private var problem: String?
    @Environment(\.values) private var values

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let found, !found.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(found) { split in
                            Button(values.words(split, currency: form.currency)) { copy(split) }
                                .buttonStyle(.link)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 240)
            } else if found != nil {
                Text(none).foregroundStyle(.secondary)
            } else if problem == nil {
                Text("Looking for splits…").foregroundStyle(.secondary)
            }
            if let problem { ProblemText(problem) }
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
        .task {
            do {
                found = try await client?.splits(on: form.account, payee: form.payee) ?? []
            } catch {
                problem = ErrorWords(error).sentence
            }
        }
    }

    private var none: String {
        let payee = form.payee.trimmingCharacters(in: .whitespaces)
        return "No split transactions\(payee.isEmpty ? "" : " from \(payee)") on "
            + "\(form.accountName) yet."
    }

    private func copy(_ split: SplitTransaction) {
        Task {
            do {
                if let lines = try await client?.splitLines(of: split.id) {
                    use(lines)
                } else {
                    problem = "That transaction is no longer a split."
                }
            } catch {
                problem = ErrorWords(error).sentence
            }
        }
    }
}
