import PurserKit
import SwiftUI

/// A new line of a budget: a category, and its amount a month or a year.
struct NewLineSheet: View {
    let categories: CategoryList
    let save: (_ category: String, BudgetPeriod, Money) async throws -> Void

    @State private var category: String?
    @State private var period = BudgetPeriod.monthly
    @State private var amount: Money?

    var body: some View {
        FormSheet(title: "New Budget Line", action: "Add Line", save: add) {
            FormRow("Category", field: "category") {
                CategoryFieldView(value: $category, list: categories)
            }
            FormRow("Period", field: "period") {
                Picker("Period", selection: $period) {
                    ForEach(BudgetPeriod.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                if period == .yearly {
                    FormHelp(BudgetWords.yearlyToAdd).frame(maxWidth: 260, alignment: .leading)
                }
            }
            FormRow("Amount", field: "amount") {
                AmountFieldView(value: $amount, currency: BudgetWords.currency)
            }
        }
        .helpTopic(.budgets)
    }

    private func add() async throws {
        guard let category else { throw FieldProblem("category", BudgetWords.missingLine) }
        guard let amount else { throw FieldProblem("amount", BudgetWords.missingLine) }
        guard !amount.isNegative else {
            throw FieldProblem("amount", BudgetWords.missingAmount)
        }
        try await save(category, period, amount)
    }
}

/// Twelve amounts for a monthly line. A blank month uses the line's own.
struct SeasonalSheet: View {
    let name: String
    let base: Money
    let hasMonths: Bool
    let save: ([Money?]?) async throws -> Void

    @State private var months: [Money?]
    @State private var problem: ErrorWords?
    @State private var isClearing = false
    @Environment(\.values) private var values
    @Environment(\.sheet) private var sheet

    init(
        name: String, base: Money, months: [Money?]?,
        save: @escaping ([Money?]?) async throws -> Void
    ) {
        self.name = name
        self.base = base
        hasMonths = months != nil
        self.save = save
        _months = State(initialValue: months ?? Array(repeating: nil, count: 12))
    }

    var body: some View {
        FormSheet(
            title: "Seasonal amounts for \(name)", action: "Save Seasonal Amounts",
            isReady: isReady, save: submit
        ) {
            FormHelp(
                BudgetWords.seasonal(base: values.money(base, currency: BudgetWords.currency))
            )
            .frame(maxWidth: 360, alignment: .leading)
            .padding(.bottom, 4)
            ForEach(months.indices, id: \.self) { month in
                FormRow(values.monthNames[month], field: "\(month)") {
                    AmountFieldView(value: $months[month], currency: BudgetWords.currency)
                }
            }
            if hasMonths {
                VStack(alignment: .leading, spacing: 6) {
                    Button("Use One Amount Every Month", action: clear).disabled(isClearing)
                    if let problem { FailureView(words: problem).announces(problem.sentence) }
                }
                .padding(.top, 4)
            }
        }
        .helpTopic(.budgets)
    }

    private func isReady(_ state: FormState) -> Bool { !isClearing }

    private func submit() async throws {
        if let month = months.firstIndex(where: { $0?.isNegative == true }) {
            throw FieldProblem("\(month)", BudgetWords.missingAmount)
        }
        try await save(months.allSatisfy { $0 == nil } ? nil : months)
    }

    private func clear() {
        isClearing = true
        Task {
            defer { isClearing = false }
            do {
                try await save(nil)
                sheet?.close()
            } catch {
                problem = ErrorWords(error)
            }
        }
    }
}

/// Another name for a budget. A budget whose name was taken while it was archived is restored with
/// its new one.
struct RenameSheet: View {
    private let old: String
    private let restores: Bool
    private let save: (String) async throws -> Void
    @State private var name: String

    init(name: String, restores: Bool, save: @escaping (String) async throws -> Void) {
        old = name
        self.restores = restores
        self.save = save
        _name = State(initialValue: name)
    }

    var body: some View {
        FormSheet(
            title: restores ? "Restore Budget" : "Rename Budget",
            action: restores ? "Rename and Restore" : "Rename",
            field: field, isReady: isReady, save: submit
        ) {
            if restores {
                FormHelp(BudgetWords.nameTaken(old)).frame(maxWidth: 340, alignment: .leading)
            }
            FormRow("Name", field: "name") {
                TextField("Name", text: $name)
                    .frame(width: 260)
                    .onChange(of: name) {
                        name = String(name.prefix(NewBudgetForm.nameLength))
                    }
            }
        }
        .helpTopic(.budgets)
    }

    private func field(of error: any Error) -> String? {
        if case PurserError.refused(status: 409, _, _, _, _) = error { "name" } else { nil }
    }

    private func isReady(_ state: FormState) -> Bool {
        !trimmed.isEmpty && (!restores || trimmed != old)
    }

    private func submit() async throws { try await save(trimmed) }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
}
