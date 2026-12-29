import AppKit
import PurserKit

// An amount, changed in its cell. Tab saves it and goes on to the next one.

extension BudgetsPage: NSTextFieldDelegate {
    func editors(for row: BudgetRow) -> RowEditors? {
        guard canWrite, let version = model.editable(row), let target = model.target(row),
            let view = model.view, let budget = model.budget
        else { return nil }
        let field = AmountField(
            value: version.amount, currency: BudgetWords.currency, values: values)
        field.setAccessibilityLabel("\(target.period.label) budget for \(row.name)")
        field.setAccessibilityIdentifier("budgets.amount")
        field.toolTip = target.period == .monthly ? "A month" : "A year"
        field.delegate = self
        editing = row.id
        return RowEditors(cells: ["budget": field]) { [weak self, weak field] in
            guard let self, let field else { return }
            guard field.problem == nil, let amount = field.value, !amount.isNegative else {
                next = nil
                throw FieldProblem("budget", BudgetWords.missingAmount)
            }
            let edit = BudgetEdit(target, amount: amount, in: view)
            // Tab goes past an amount that nobody changed.
            let isSame = next != nil && amount == version.amount
            if !isSame, !edit.changesNothing(of: target, in: view) {
                do {
                    try await write(edit, in: budget.id)
                } catch {
                    next = nil
                    throw error
                }
            }
            goOn()
        }
    }

    func control(
        _ control: NSControl, textView: NSTextView, doCommandBy selector: Selector
    ) -> Bool {
        let isBack = selector == #selector(NSResponder.insertBacktab)
        guard isBack || selector == #selector(NSResponder.insertTab), let editing,
            table.isEditing
        else { return false }
        next = neighbour(of: editing, before: isBack) ?? editing
        table.saveEdit()
        return true
    }

    /// The next amount that can be changed, round from the last to the first.
    private func neighbour(of id: BudgetRow.ID, before: Bool) -> BudgetRow.ID? {
        // In the order they are listed, without those in a section that is closed.
        let rows = (0..<table.table.numberOfRows).compactMap(table.row(atTableRow:))
            .filter { model.editable($0) != nil }
        guard let index = rows.firstIndex(where: { $0.id == id }), rows.count > 1 else {
            return nil
        }
        return rows[(index + (before ? rows.count - 1 : 1)) % rows.count].id
    }

    /// Opens the next amount once the table has closed this one.
    private func goOn() {
        guard let id = next else { return }
        next = nil
        Task { [weak self] in
            for _ in 0..<100 where self?.table.isEditing == true {
                try? await Task.sleep(for: .milliseconds(10))
            }
            guard let self, !table.isEditing else { return }
            table.select(id, scroll: true)
            table.beginEditing(id)
        }
    }
}
