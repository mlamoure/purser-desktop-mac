import AppKit
import PurserKit
import SwiftUI

// What a person can do with rows of any account. The menu bar acts on the selection, a row's menu
// on the rows it was opened on. What changes one row is `AccountEditing`'s; what changes several at
// once is here.

extension TransactionRowsPage {
    func canPerformOnRows(_ command: CommandID) -> Bool {
        guard let parts else { return false }
        let items = selectedRows
        let rows = items.map(\.row)
        return switch command {
        case .showMemos: true
        case .markCleared: hasEverySelected && parts.changes.marking(rows) != nil
        case .category where items.count > 1:
            hasEverySelected && !table.isEditing && parts.changes.takeCategory(rows)
        case .sendToAI where items.count > 1:
            hasEverySelected && !table.isEditing && canSendToAI(rows)
        case .showHistory: items.count == 1
        case .goToSchedule: items.count == 1 && items[0].words.schedule != nil
        case .openInRegister: items.count == 1 && register(of: items[0]) != nil
        default: editing.canPerform(command)
        }
    }

    func titleOnRows(_ command: CommandID) -> String? {
        command == .markCleared
            ? Self.markTitle(parts?.changes.marking(selectedRows.map(\.row)))
            : editing.commandTitle(command)
    }

    func statusOnRows(_ command: CommandID) -> CommandStatus? {
        guard command == .sendToAI, selectedRows.count > 1, let asker = parts?.asker
        else { return editing.commandStatus(command) }
        return askStatus(asker)
    }

    private func askStatus(_ asker: CategoryAsker) -> CommandStatus {
        CommandStatus(
            reason: asker.isConfigured == false
                ? "No AI model is set up to choose categories." : CategoryAsker.help,
            isRunning: asker.isAsking)
    }

    func performOnRows(_ command: CommandID) {
        let items = selectedRows
        switch command {
        case .showMemos:
            session.showsMemos.toggle()
            shown.showsMemos = session.showsMemos
            fitLines()
            drawRows()
        case .markCleared: toggleMark(of: items)
        case .category where items.count > 1: chooseCategory(for: items)
        case .sendToAI where items.count > 1: sendToAI(items)
        case .showHistory: if let item = items.first { showDetails(of: item) }
        case .goToSchedule: if let item = items.first { goToSchedule(of: item) }
        case .openInRegister: if let item = items.first { openInRegister(item) }
        default: editing.perform(command)
        }
    }

    private static func markTitle(_ marks: Bool?) -> String {
        marks == false ? "Mark as Not Cleared" : "Mark as Cleared"
    }

    /// Rows that are selected but not read yet cannot be changed: nobody has seen them.
    private var hasEverySelected: Bool { table.everyRowExcept == nil }

    private func canSendToAI(_ rows: [RegisterTransaction]) -> Bool {
        guard let asker = parts?.asker, asker.isConfigured == true, !asker.isAsking,
            session.person?.canWrite != false
        else { return false }
        return rows.contains { parts?.changes.takeCategory([$0]) == true }
    }

    // MARK: A row's menu

    func menu(for items: [RegisterItem]) -> NSMenu? {
        let items = AccountPage.transactions(items)
        guard let first = items.first, let parts else { return nil }
        let rows = items.map(\.row)
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(
            _ command: CommandID, title: String? = nil, isEnabled: Bool,
            _ run: @escaping () -> Void
        ) {
            let title = title ?? CommandTable.commands[command]?.title ?? ""
            menu.addItem(ActionItem(title, isEnabled: isEnabled, run: run))
        }
        if items.count > 1 {
            add(.category, isEnabled: !table.isEditing && parts.changes.takeCategory(rows)) {
                [weak self] in self?.chooseCategory(for: items)
            }
            add(.sendToAI, isEnabled: !table.isEditing && canSendToAI(rows)) {
                [weak self] in self?.sendToAI(items)
            }
            menu.items.last?.toolTip = askStatus(parts.asker).reason
        }
        let marks = parts.changes.marking(rows)
        add(.markCleared, title: Self.markTitle(marks), isEnabled: marks != nil) { [weak self] in
            self?.toggleMark(of: items)
        }
        menu.addItem(.separator())
        add(.openInRegister, isEnabled: items.count == 1 && register(of: first) != nil) {
            [weak self] in self?.openInRegister(first)
        }
        if items.count == 1, first.words.schedule != nil {
            add(.goToSchedule, isEnabled: true) { [weak self] in
                self?.goToSchedule(of: first)
            }
        }
        add(.showHistory, isEnabled: items.count == 1) { [weak self] in
            self?.showDetails(of: first)
        }
        menu.addItem(.separator())
        editing.menu(for: items).forEach(menu.addItem)
        return menu
    }

    // MARK: Showing

    func showDetails(of item: RegisterItem) {
        if let own = editing.preview(of: item) { return table.showPreview(own, for: item.id) }
        guard let client = session.client else { return }
        let content = NSHostingController(
            rootView: HistoryPopover(
                words: RegisterRowWords(item.row, in: item.context), id: item.row.id,
                client: client, values: session.values))
        content.sizingOptions = [.preferredContentSize]
        table.showPreview(content, for: item.id)
    }

    /// The row in its own account's register.
    private func register(of item: RegisterItem) -> Route? {
        parts?.accounts.account(of: item.row).map { .account($0.id, transaction: item.row.id) }
    }

    private func goToSchedule(of item: RegisterItem) {
        guard let schedule = item.words.schedule else { return }
        context.navigator.go(.schedule(schedule.id, occurrence: nil))
    }

    func openInRegister(_ item: RegisterItem) {
        if let route = register(of: item) { context.navigator.go(route) }
    }

    // MARK: Changes

    /// Marks the rows, or takes their marks away.
    func toggleMark(of items: [RegisterItem]) {
        guard let changes = parts?.changes, let window = view.window else { return }
        let rows = items.map(\.row)
        guard let cleared = changes.marking(rows) else { return }
        // Of rows with and without a mark, only those without one change.
        let changing = rows.filter { changes.marking([$0]) == cleared }
        change("The mark was not changed.", in: window) {
            try await UndoableWrite.irreversibly(in: window) {
                try await changes.mark(changing, cleared: cleared)
            }
        }
    }

    func chooseCategory(for items: [RegisterItem]) {
        guard let parts, let window = view.window, parts.changes.takeCategory(items.map(\.row))
        else { return }
        CategorySheet(
            items: items, changes: parts.changes, values: session.values,
            list: CategoryList(
                categories: parts.accounts.categories, accounts: [], account: nil,
                offer: .init(transfers: false))
        ) { [weak self] rows, category in
            try await self?.give(rows, category, in: window)
        }
        .environment(\.values, session.values)
        .present(in: window)
    }

    private func give(_ rows: [RegisterTransaction], _ category: String, in window: NSWindow)
        async throws
    {
        guard let changes = parts?.changes else { return }
        try await UndoableWrite.irreversibly(in: window) { [weak self] in
            let replaced = try await changes.change(rows.map(\.id), category: category)
            self?.follow(replaced)
        }
    }

    func sendToAI(_ items: [RegisterItem]) {
        guard let asker = parts?.asker, let window = view.window else { return }
        let ids = items.map(\.row.id)
        change("The transactions were not sent.", in: window) { [weak self] in
            if let limit = CategoryAsker.limit(of: ids.count) {
                guard
                    await Alerts.confirm(
                        "Send \(CategoryAsker.most) transactions to the AI?", detail: limit,
                        action: "Send to AI", undoable: true, in: window)
                else { return }
            }
            try await UndoableWrite.irreversibly(in: window) {
                let replaced = try await asker.ask(ids)
                self?.follow(replaced)
            }
            if let summary = asker.summary {
                AccessibilityNotification.Announcement(summary).post()
            }
        }
    }

    private func change(
        _ failure: String, in window: NSWindow, _ run: @escaping () async throws -> Void
    ) {
        Task {
            do { try await run() } catch is CancellationError {} catch {
                Alerts.show(error, title: failure, in: window)
            }
        }
    }
}
