import AppKit
import PurserKit
import SwiftUI

// What a person can do with a budget and with one of its lines.

extension BudgetsPage: CommandHandling {
    var canWrite: Bool { session.person?.canWrite ?? true }

    func canPerform(_ command: CommandID) -> Bool {
        // Return is this command's key, and belongs to whatever else has the keyboard.
        if command == .editTransaction, view.window?.firstResponder !== table.table { return false }
        return canPerform(command, on: current)
    }

    func canPerform(_ command: CommandID, on row: BudgetRow?) -> Bool {
        switch command {
        case .previousPeriod: return model.view?.moved(by: -1) != nil
        case .nextPeriod: return model.view?.moved(by: 1) != nil
        case .currentPeriod: return model.view.map { !$0.isCurrent } ?? false
        case .toggleBalanceChart: return hasChart
        case .newBudget: return canWrite && model.budgets != nil && session.today != nil
        default: break
        }
        guard canWrite, let budget = model.budget else { return false }
        switch command {
        case .newBudgetLine: return !budget.isArchived && model.isCurrent
        case .renameBudget: return true
        case .copyBudget: return !budget.isArchived && session.today != nil
        case .activateBudget: return !budget.isActive && !budget.isArchived
        case .archiveBudget: return !budget.isArchived
        case .restoreBudget: return budget.isArchived
        case .deleteBudget: return !budget.isActive
        case .editTransaction, .delete: return row.flatMap(model.editable) != nil
        case .seasonalAmounts:
            return row.flatMap(model.editable) != nil
                && row.flatMap(model.target)?.period == .monthly
        default: return false
        }
    }

    func commandTitle(_ command: CommandID) -> String? {
        switch command {
        case .editTransaction: "Edit Amount"
        case .delete: "Delete Line…"
        case .currentPeriod: model.view?.currentLabel
        case .toggleBalanceChart: showsChart ? "Hide Chart" : "Show Chart"
        default: nil
        }
    }

    func commandStatus(_ command: CommandID) -> CommandStatus? {
        command == .deleteBudget && model.budget?.isActive == true
            ? CommandStatus(reason: BudgetWords.activeStays) : nil
    }

    func perform(_ command: CommandID) { perform(command, on: current) }

    func perform(_ command: CommandID, on row: BudgetRow?) {
        guard canPerform(command, on: row) else { return }
        switch command {
        case .previousPeriod: return model.show(month: model.view?.moved(by: -1))
        case .nextPeriod: return model.show(month: model.view?.moved(by: 1))
        case .currentPeriod: return model.show(month: nil)
        case .toggleBalanceChart: return showsChart.toggle()
        case .newBudget: return showNewBudget(copying: nil)
        default: break
        }
        guard let budget = model.budget else { return }
        switch command {
        case .newBudgetLine: showNewLine(in: budget)
        case .renameBudget: showRename(budget, restores: false)
        case .copyBudget: showNewBudget(copying: budget.id)
        case .activateBudget: change { try await $0.change(budget.id, .activate) }
        case .archiveBudget:
            ask(BudgetWords.archive(budget), "Archive") {
                try await $0.change(budget.id, .archive)
            }
        case .restoreBudget: restore(budget)
        case .deleteBudget:
            ask(BudgetWords.delete(budget), "Delete") { try await $0.delete(budget.id) }
        case .editTransaction: if let row { table.beginEditing(row.id) }
        case .seasonalAmounts: if let row { showSeasonal(row, in: budget) }
        case .delete: if let row { remove(row, from: budget) }
        default: break
        }
    }

    // MARK: Changes

    /// Makes a change, and says why when it is refused.
    private func change(_ work: @escaping (BudgetsModel) async throws -> Void) {
        guard let window = view.window else { return }
        Task { [model] in
            do {
                try await UndoableWrite.irreversibly(in: window) { try await work(model) }
            } catch is CancellationError {
            } catch {
                Alerts.show(error, in: window)
            }
        }
    }

    private func ask(
        _ question: (title: String, detail: String), _ action: String,
        then work: @escaping (BudgetsModel) async throws -> Void
    ) {
        guard let window = view.window else { return }
        Task {
            let isSure = await Alerts.confirm(
                question.title, detail: question.detail, action: action, undoable: false,
                in: window)
            if isSure { change(work) }
        }
    }

    /// A name that another budget took meanwhile is asked for again.
    private func restore(_ budget: Budget) {
        guard let window = view.window else { return }
        Task { [model] in
            do {
                try await UndoableWrite.irreversibly(in: window) {
                    try await model.change(budget.id, .restore(name: nil))
                }
            } catch PurserError.refused(status: 409, _, _, _, _) {
                showRename(budget, restores: true)
            } catch is CancellationError {
            } catch {
                Alerts.show(error, in: window)
            }
        }
    }

    /// Sends a change of a line's amounts.
    func write(_ edit: BudgetEdit, in budget: Budget.ID) async throws {
        guard let window = view.window else { return }
        try await UndoableWrite.irreversibly(in: window) { [model] in
            try await model.save(edit.entries, in: budget)
        }
    }

    // MARK: Removing a line

    private func remove(_ row: BudgetRow, from budget: Budget) {
        guard let target = model.target(row), let view = model.view else { return }
        func send(_ removal: BudgetRemoval) {
            change { try await $0.save([removal.entry], in: budget.id) }
        }
        let removal = BudgetRemoval(target, in: view, values: values)
        guard let year = view.removalYear(target) else {
            return ask(removal.question(row.name), "Remove Line") {
                try await $0.save([removal.entry], in: budget.id)
            }
        }
        guard let window = self.view.window else { return }
        let alert = NSAlert()
        alert.messageText = "Remove \(row.name) from this budget?"
        alert.informativeText = BudgetWords.removal(from: year)
        let now = alert.addButton(withTitle: "Remove from \(year)")
        now.hasDestructiveAction = true
        // Return does nothing that cannot be undone.
        now.keyEquivalent = ""
        alert.addButton(withTitle: "From Next Year")
        alert.addButton(withTitle: "Cancel")
        Task {
            switch await alert.beginSheetModal(for: window.frontSheet) {
            case .alertFirstButtonReturn: send(removal)
            case .alertSecondButtonReturn:
                send(BudgetRemoval(target, nextYear: true, in: view, values: values))
            default: break
            }
        }
    }

    // MARK: Sheets

    private func showNewBudget(copying source: Budget.ID?) {
        guard let window = view.window, let today = session.today else { return }
        NewBudgetSheet(
            form: NewBudgetForm(budgets: model.budgets ?? [], today: today, copying: source),
            names: model.names, read: { [model] in try await model.suggestions(lookback: $0) }
        ) { [model] form in
            try await UndoableWrite.irreversibly(in: window) { try await model.create(form) }
        }
        .present(in: window, values: values)
    }

    private func showNewLine(in budget: Budget) {
        guard let window = view.window, let view = model.view else { return }
        NewLineSheet(categories: model.categoryList) { [model] category, period, amount in
            let entry = BudgetEntry(
                category: category, period: period, amount: amount, from: view.effective(period))
            try await UndoableWrite.irreversibly(in: window) {
                try await model.save([entry], in: budget.id)
            }
        }
        .environment(\.values, values)
        .present(in: window)
    }

    private func showSeasonal(_ row: BudgetRow, in budget: Budget) {
        guard let window = view.window, let target = model.target(row), let view = model.view,
            let base = model.editable(row)?.amount
        else { return }
        SeasonalSheet(name: row.name, base: base, months: view.shown(target).monthAmounts) {
            [weak self] months in
            let edit = BudgetEdit(target, amount: base, months: .set(months), in: view)
            try await self?.write(edit, in: budget.id)
        }
        .environment(\.values, values)
        .present(in: window)
    }

    private func showRename(_ budget: Budget, restores: Bool) {
        guard let window = view.window else { return }
        RenameSheet(name: budget.name, restores: restores) { [model] name in
            try await UndoableWrite.irreversibly(in: window) {
                try await model.change(
                    budget.id, restores ? .restore(name: name) : .rename(name))
            }
        }
        .environment(\.values, values)
        .present(in: window)
    }

    // MARK: The menu of a row

    func menu(for rows: [BudgetRow]) -> NSMenu? {
        guard rows.count == 1, let row = rows.first else { return nil }
        let menu = NSMenu()
        for command in [CommandID.editTransaction, .seasonalAmounts, .delete]
        where canPerform(command, on: row) {
            if command == .delete { menu.addItem(.separator()) }
            menu.addItem(
                BudgetMenuItem(
                    commandTitle(command) ?? CommandTable.commands[command]?.title ?? ""
                ) { [weak self] in self?.perform(command, on: row) })
        }
        return menu.items.isEmpty ? nil : menu
    }
}

/// An item of a row's menu. It acts on the row it was made for, selected or not.
private final class BudgetMenuItem: NSMenuItem {
    private let act: () -> Void

    init(_ title: String, act: @escaping () -> Void) {
        self.act = act
        super.init(title: title, action: #selector(choose), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not from a nib") }

    @objc private func choose() { act() }
}
