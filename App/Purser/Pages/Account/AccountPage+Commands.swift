import AppKit
import PurserKit
import SwiftUI

// What a person can do on the page. The menu bar acts on the selection, a row's menu on the rows it
// was opened on.

extension AccountPage: CommandChecking {
    func canPerform(_ command: CommandID) -> Bool {
        guard let model else { return false }
        // The register's rows are out of sight.
        if let shownOwnView { return shownOwnView.canPerform(command) }
        switch command {
        case .toggleBalanceChart: return model.chart != nil
        case .showMemos, .showVoided: return true
        case .showEstimateDetails: return !layout.hasOwnChart && model.chart?.forecast != nil
        case .findNext: return !model.filters.search.isEmpty && (model.total ?? 0) > 0
        case .useSelectionForFind: return selectedRows.count == 1
        case .markCleared: return model.marking(selectedRows.map(\.row)) != nil && hasEverySelected
        case .showHistory: return selectedRows.count == 1
        case .goToSchedule: return selectedRows.count == 1 && selectedRows[0].words.schedule != nil
        default: return actions?.canPerform(command) == true
        }
    }

    func commandTitle(_ command: CommandID) -> String? {
        if let title = shownOwnView?.commandTitle(command) { return title }
        return switch command {
        case .toggleBalanceChart:
            layout.showsChart ? "Hide Balance Chart" : "Show Balance Chart"
        case .markCleared:
            Self.markTitle(model?.marking(selectedRows.map(\.row)))
        default: actions?.commandTitle(command)
        }
    }

    func isOn(_ command: CommandID) -> Bool {
        if let shownOwnView { return shownOwnView.isOn(command) }
        return switch command {
        case .showMemos: shown.showsMemos
        case .showVoided: model?.filters.showsVoided == true
        default: (actions as? any CommandChecking)?.isOn(command) == true
        }
    }

    func perform(_ command: CommandID) {
        if let shownOwnView { return shownOwnView.perform(command) }
        switch command {
        case .toggleBalanceChart:
            layout.showsChart.toggle()
            if let window = view.window { ChartFolds.set(layout.showsChart, in: window) }
            context.navigator.pageChanged()
        case .showMemos:
            showsMemos.toggle()
            shown.showsMemos = showsMemos
            table.linesPerRow = shown.showsMemos ? 2 : 1
        case .showVoided: model?.filters.showsVoided.toggle()
        case .showEstimateDetails: showEstimates()
        case .findNext: findNext()
        case .useSelectionForFind: findSelection()
        case .markCleared: toggleMark(of: selectedRows)
        case .showHistory: if let row = selectedRows.first { showHistory(row) }
        case .goToSchedule: if let row = selectedRows.first { goToSchedule(of: row) }
        default: actions?.perform(command)
        }
    }

    private func goToSchedule(of item: RegisterItem) {
        guard let schedule = item.words.schedule else { return }
        context.navigator.go(.schedule(schedule.id, occurrence: nil))
    }

    private static func markTitle(_ marks: Bool?) -> String {
        marks == false ? "Mark as Not Cleared" : "Mark as Cleared"
    }

    /// Rows that are selected but not read yet cannot be marked: nobody has seen them.
    private var hasEverySelected: Bool { table.everyRowExcept == nil }

    // MARK: A row's menu

    func menu(for items: [RegisterItem]) -> NSMenu? {
        let rows = Self.transactions(items)
        guard let first = rows.first else { return nil }
        let menu = NSMenu()
        let marks = model?.marking(rows.map(\.row))
        menu.addItem(
            ActionItem(Self.markTitle(marks), isEnabled: marks != nil) { [weak self] in
                self?.toggleMark(of: rows)
            })
        menu.addItem(
            ActionItem("Show History", isEnabled: rows.count == 1) { [weak self] in
                self?.showHistory(first)
            })
        if rows.count == 1, first.words.schedule != nil {
            menu.addItem(
                ActionItem("Go to Schedule") { [weak self] in self?.goToSchedule(of: first) })
        }
        let options = AccountOptionCommands(
            session: session, window: view.window, account: id)
        if options.canPerform(.mergeSplitEntries) {
            // Shorter than in the Account menu: the word the web's register and its help have.
            menu.addItem(ActionItem("Match…") { options.perform(.mergeSplitEntries) })
        }
        if let more = AccountSlots.rowMenu?(self, rows), !more.isEmpty {
            menu.addItem(.separator())
            more.forEach(menu.addItem)
        }
        menu.autoenablesItems = false
        return menu
    }

    // MARK: Changes

    /// Marks the rows, or takes their marks away. The page and the server decide the same way which
    /// rows can be marked; when the server knows better, it says why.
    func toggleMark(of items: [RegisterItem]) {
        let rows = items.map(\.row)
        guard let model, let window = view.window, let cleared = model.marking(rows) else { return }
        // Of rows with and without a mark, only those without one change.
        let changing = rows.filter { model.marking([$0]) == cleared }
        Task {
            do {
                try await UndoableWrite.irreversibly(in: window) {
                    try await model.mark(changing, cleared: cleared)
                }
            } catch is CancellationError {
            } catch { Alerts.show(error, title: "The mark was not changed.", in: window) }
        }
    }

    func keep(_ entry: OlderSplitEntries.Entry) {
        guard let model, let window = view.window else { return }
        Task {
            do {
                try await UndoableWrite.irreversibly(in: window) { try await model.keep(entry) }
            } catch { Alerts.show(error, title: "The entry was not kept.", in: window) }
        }
    }

    // MARK: Showing

    /// A day of the chart: its rows, in the view that has them.
    func open(_ day: LedgerDay) {
        // The day replaces what was searched, so the field must say so.
        if model?.filters.search.isEmpty == false { context.navigator.search(for: "") }
        model?.show(day)
    }

    func showDetails(of item: RegisterItem) {
        if let own = AccountSlots.preview?(self, item) {
            return table.showPreview(own, for: item.id)
        }
        showHistory(item)
    }

    private func showHistory(_ item: RegisterItem) {
        guard let client = session.client else { return }
        let content = NSHostingController(
            rootView: HistoryPopover(
                words: RegisterRowWords(item.row, in: item.context), id: item.row.id,
                client: client, values: session.values))
        content.sizingOptions = [.preferredContentSize]
        table.showPreview(content, for: item.id)
    }

    /// Shows a row's history once the row is there: what a link to a change is about.
    func showHistory(of transaction: String) {
        whenShown(transaction) { [weak self] in self?.showHistory($0) }
    }

    /// Does something with a row a link leads to, at once or when it has been read and selected.
    func whenShown(_ transaction: String, _ act: @escaping (RegisterItem) -> Void) {
        awaited = (transaction, act)
        meetAwaited()
    }

    func meetAwaited() {
        guard let awaited, let row = selectedRows.first, row.row.id == awaited.row else { return }
        self.awaited = nil
        // Once the table has scrolled to it.
        Task { awaited.act(row) }
    }

    func showEstimates() {
        guard let request = model?.chart, request.forecast != nil, let window = view.window
        else { return }
        EstimateSheet(request: request, session: session).present(in: window)
    }

    /// Searches this account for the selected row's payee.
    private func findSelection() {
        guard let name = selectedRows.first?.words.name else { return }
        context.navigator.search(for: Self.searchText(for: name))
    }

    /// In quotes, words with a sign or a colon are not read as a condition.
    static func searchText(for name: String) -> String {
        let isPlain = name.allSatisfy { $0.isLetter || $0.isNumber }
        return isPlain ? name : "\"\(name.replacingOccurrences(of: "\"", with: " "))\""
    }
}

/// A menu item for rows that need not be the selected ones.
@MainActor final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(
        _ title: String, isEnabled: Bool = true, isOn: Bool = false, run: @escaping () -> Void
    ) {
        self.run = run
        super.init(title: title, action: #selector(choose), keyEquivalent: "")
        target = self
        self.isEnabled = isEnabled
        state = isOn ? .on : .off
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not from a nib") }

    @objc private func choose() { run() }
}
