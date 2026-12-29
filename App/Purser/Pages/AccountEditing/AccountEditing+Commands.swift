import AppKit
import PurserKit
import SwiftUI

// The commands on one row: the menu bar's act on the selected one, a row's menu on the one it was
// opened on.

extension AccountEditing {
    /// The one selected row. A command that changes something changes nothing nobody has seen.
    private var selected: RegisterItem? {
        let rows = page?.selectedRows ?? []
        return rows.count == 1 && table.everyRowExcept == nil ? rows[0] : nil
    }

    func canPerform(_ command: CommandID) -> Bool {
        if table.isEditing { return false }
        switch command {
        case .newTransaction: return page?.canAdd == true
        // Return is this command's key, and belongs to whatever else has the keyboard.
        case .editTransaction where window?.firstResponder !== table.table: return false
        default: return selected.map { canPerform(command, on: $0) } ?? false
        }
    }

    func commandTitle(_ command: CommandID) -> String? {
        selected.flatMap { title(command, on: $0) }
    }

    func commandStatus(_ command: CommandID) -> CommandStatus? {
        switch command {
        case .newTransaction: page?.whyNotAdd.map { CommandStatus(reason: $0) }
        case .category:
            selected.flatMap { editor(of: $0)?.offers($0.row).lock }.map {
                CommandStatus(reason: "\($0.reason) \($0.correction)")
            }
        case .sendToAI:
            CommandStatus(
                reason: (selected.flatMap(editor(of:)) ?? page?.newEditor)?.hasModel == false
                    ? Self.noModel : Self.askHelp)
        case .confirmCategory:
            CommandStatus(reason: "Keep this category when the bank posts the transaction.")
        default: nil
        }
    }

    func perform(_ command: CommandID) {
        if command == .newTransaction { return beginNew() }
        if let selected { perform(command, on: selected) }
    }

    private static let noModel = "No AI model is set up. Settings › AI sets one up."
    private static let askHelp =
        "Send this transaction to the AI model you set up to choose its category. Its payee, bank "
        + "text and amount are sent to it."

    // MARK: On a row

    private func title(_ command: CommandID, on item: RegisterItem) -> String? {
        let recommendation = editor(of: item)?.recommendations(item.row).first
        switch command {
        case .confirmMatch:
            if case .match? = recommendation { return nil }
            return recommendation?.accept
        case .notThisOne: return recommendation?.reject
        case .sendToAI: return RowOffers.askTitle(uncategorized: item.words.isUncategorized)
        default: return nil
        }
    }

    func canPerform(_ command: CommandID, on item: RegisterItem) -> Bool {
        guard let editor = editor(of: item), editor.canWrite else { return false }
        let offers = editor.offers(item.row)
        return switch command {
        case .editTransaction: offers.edit != nil || offers.category
        case .category: offers.category
        case .split: offers.split || offers.openSplit
        case .removeSplit: offers.removeSplit
        case .confirmMatch, .notThisOne: !editor.recommendations(item.row).isEmpty
        case .findTransfer: offers.findTransfer || offers.findBankTransfer
        case .unlinkTransfer: offers.unlinkTransfer
        case .confirmCategory: offers.confirmCategory
        case .sendToAI: offers.asksModel && editor.hasModel
        case .acceptAdjustment: offers.acceptAdjustment
        case .postTransaction: offers.post
        case .markPaid: offers.markPaid
        case .enterOccurrence, .overrideOccurrence, .skipOccurrence: offers.occurrence
        case .unmerge: offers.unmerge != nil
        case .undoValueChange: offers.reverseValueChange
        case .voidTransaction: offers.void
        case .restoreTransaction: offers.restore
        case .delete: offers.delete
        case .duplicate: offers.duplicate && page?.canAdd == true && editor.canAdd
        default: false
        }
    }

    func perform(_ command: CommandID, on item: RegisterItem) {
        guard canPerform(command, on: item), let editor = editor(of: item) else { return }
        let row = item.row
        switch command {
        case .editTransaction: edit(item, at: nil)
        case .category: edit(item, at: "category")
        case .split: beginSplit(item)
        case .removeSplit: removeSplit(item)
        case .confirmMatch, .notThisOne:
            guard let recommendation = editor.recommendations(row).first else { return }
            run(nil, once: row.id) { [weak self] in
                try await self?.decide(
                    recommendation, command == .confirmMatch ? .accept : .reject, on: item)
            }
        case .findTransfer: findTransfer(item)
        case .confirmCategory: change(row) { try await editor.confirmCategory(row) }
        case .sendToAI:
            // Not through `write`: the model may take minutes, and every save of the window would
            // wait for it.
            run(nil, once: "ask \(row.id)") { [weak self] in
                let answer = try await editor.askModel(row)
                if let window = self?.window { UndoableWrite.clear(in: window) }
                self?.note(answer.change, announces: false)
                self?.say(answer.words, on: item)
            }
        case .postTransaction: change(row) { try await editor.post(row) }
        case .restoreTransaction: change(row) { try await editor.restore(row) }
        case .enterOccurrence:
            run(nil, once: row.id) { [weak self] in
                var notice: String?
                try await self?.write { notice = try await editor.enter(row) }
                if let notice { self?.say(notice, on: item) }
            }
        case .markPaid: markPaid(item)
        case .overrideOccurrence, .voidTransaction, .acceptAdjustment: showSheet(command, item)
        case .duplicate:
            guard let today = session.today else { return }
            var fields = RowFields(row)
            fields.date = today
            beginNew((fields, editor))
        default: ask(command, item)
        }
    }

    private func edit(_ item: RegisterItem, at column: String?) {
        table.select(item.row.id, scroll: true)
        table.beginEditing(item.row.id, at: column)
    }

    private func change(
        _ row: RegisterTransaction, _ work: @escaping () async throws -> Void
    ) {
        run(nil, once: row.id) { [weak self] in try await self?.write(work) }
    }

    // MARK: Questions

    /// The changes that are only asked about.
    private func ask(_ command: CommandID, _ item: RegisterItem) {
        guard let editor = editor(of: item), let window else { return }
        let row = item.row
        let question: (ask: String, detail: String?, action: String)
        let work: () async throws -> Void
        switch command {
        case .unlinkTransfer:
            question = (
                "Unlink this transfer?", "The original bank transactions come back.", "Unlink"
            )
            work = { try await editor.unlink(row) }
        case .skipOccurrence:
            question = ("Skip this occurrence?", "It will not come back.", "Skip")
            work = { try await editor.skip(row) }
        case .delete:
            question = (
                "Delete \(item.words.name), \(item.words.amount) on \(item.context.day(row.date))?",
                "Purser keeps it in the history as void.", "Delete"
            )
            work = { try await editor.delete(row) }
        case .unmerge:
            question = (
                "Undo match?",
                "The bank transaction gets its category back and each split entry it covers is "
                    + "back on this account, waiting again.", "Undo Match"
            )
            work = { try await editor.unmerge(row) }
        case .undoValueChange:
            question = (
                "Undo this entry?",
                "Purser records a reversal; the original stays in the history.", "Undo Entry"
            )
            work = { try await editor.reverseValueChange(row) }
        default: return
        }
        run(nil) { [weak self] in
            guard
                await Alerts.confirm(
                    question.ask, detail: question.detail, action: question.action,
                    undoable: false, in: window)
            else { return }
            try await self?.write(work)
        }
    }

    private func removeSplit(_ item: RegisterItem) {
        guard let editor = editor(of: item), let window else { return }
        run(nil) { [weak self] in
            guard
                await Alerts.confirm(
                    SplitDraft.removeQuestion, detail: SplitDraft.removeDetail,
                    action: "Remove Split", keep: "Keep Split", undoable: false, in: window)
            else { return }
            try await self?.write { try await editor.removeSplit(item.row) }
        }
    }

    // MARK: Sheets

    private func showSheet(_ command: CommandID, _ item: RegisterItem) {
        guard let editor = editor(of: item), let today = session.today
        else { return }
        let row = item.row
        let (amount, day) = (item.words.amount, item.context.day(row.date))
        Task {
            switch command {
            case .voidTransaction:
                await present(
                    VoidSheet(
                        question: "Void \(amount) on \(day)? It will count zero and stay in the "
                            + "register as history; no sync brings it back. Void only a row that "
                            + "should not exist: a real row in the wrong category is recategorized "
                            + "instead."
                    ) { note in
                        try await self.write { try await editor.void(row, note: note) }
                    })
            case .acceptAdjustment:
                await present(
                    AcceptAdjustmentSheet(
                        question: "Accept this adjustment of \(amount) as it is? Purser records "
                            + "who accepted it and when."
                    ) { note in
                        try await self.write { try await editor.acceptAdjustment(row, note: note) }
                    })
            case .overrideOccurrence:
                await present(
                    OverrideSheet(
                        amount: row.amount, date: row.date, today: today,
                        currency: item.context.currency
                    ) { amount, date in
                        try await self.write {
                            try await editor.override(row, amount: amount, date: date)
                        }
                    })
            default: break
            }
        }
    }

    private func markPaid(_ item: RegisterItem) {
        guard let editor = editor(of: item), let window else { return }
        let row = item.row
        switch editor.payment(row) {
        case .postAsEntered:
            run(nil) { [weak self] in
                guard
                    await Alerts.confirm(
                        "Mark \(item.words.name) paid?",
                        detail: "This account has no bank feed, so there is no bank transaction to "
                            + "match. Paid posts this as entered, \(item.words.amount) on "
                            + "\(item.context.day(row.date)), and it counts in the balance now.",
                        action: "Mark Paid", undoable: false, in: window)
                else { return }
                try await self?.write { try await editor.post(row) }
            }
        case .pickTransfer: pickBankTransfer(item)
        case .pickRow:
            let picker = editor.paymentPicker(row)
            Task {
                var question: RegisterEditor.BankTextQuestion?
                await present(
                    RowPickerSheet(picker: picker) { _ in
                        try await self.write { question = try await editor.pay(row, picker) }
                    })
                offer(question, on: item)
            }
        }
    }

    private func pickBankTransfer(_ item: RegisterItem) {
        guard let editor = editor(of: item) else { return }
        let picker = editor.bankTransferPicker(item.row)
        Task {
            await present(
                RowPickerSheet(picker: picker) { _ in
                    try await self.write {
                        try await editor.link(item.row, toBankTransfer: picker)
                    }
                })
        }
    }

    private func findTransfer(_ item: RegisterItem) {
        guard let editor = editor(of: item) else { return }
        if editor.offers(item.row).findBankTransfer { return pickBankTransfer(item) }
        let picker = editor.transferPicker(item.row)
        Task {
            var opensRule = false
            await present(
                RowPickerSheet(picker: picker) { answer in
                    switch answer {
                    case .reject: try await self.write { try await editor.reject(picker) }
                    case .chosen, .adjust, .none:
                        var rule: String?
                        try await self.write { rule = try await editor.link(picker) }
                        opensRule = answer == .adjust && rule != nil
                    }
                })
            if opensRule { SettingsRegistry.open("rules", nil) }
        }
    }

    // MARK: A row's menu

    private static let groups: [[CommandID]] = [
        [.confirmMatch, .notThisOne],
        [.editTransaction, .category, .split, .removeSplit, .confirmCategory, .sendToAI],
        [.acceptAdjustment, .findTransfer, .unlinkTransfer, .unmerge, .undoValueChange],
        [.enterOccurrence, .overrideOccurrence, .markPaid, .postTransaction, .skipOccurrence],
        [.duplicate, .voidTransaction, .restoreTransaction, .delete],
    ]

    /// As on the web, a row offers only what it can do; the menu bar has the rest, dimmed.
    func menu(for items: [RegisterItem]) -> [NSMenuItem] {
        var menu: [NSMenuItem] = []
        func add(_ group: [NSMenuItem]) {
            if !group.isEmpty, !menu.isEmpty { menu.append(.separator()) }
            menu += group
        }
        if items.count == 1, let item = items.first, !table.isEditing {
            for group in Self.groups {
                add(
                    group.compactMap { command in
                        let isDimmed =
                            command == .sendToAI && editor(of: item)?.hasModel == false
                            && editor(of: item)?.offers(item.row).asksModel == true
                        guard isDimmed || canPerform(command, on: item) else { return nil }
                        let entry = ActionItem(
                            title(command, on: item) ?? CommandTable.commands[command]?.title ?? "",
                            isEnabled: !isDimmed
                        ) { [weak self] in self?.perform(command, on: item) }
                        if command == .sendToAI {
                            entry.toolTip = isDimmed ? Self.noModel : Self.askHelp
                        }
                        return entry
                    })
            }
        }
        add(agentItems(for: items))
        return menu
    }

    /// The agent's commands are the window's; here they are about the rows of the menu.
    private func agentItems(for items: [RegisterItem]) -> [NSMenuItem] {
        let center = CommandCenter.shared
        return [CommandID.askAboutSelection, .haveAgentChange, .addToQuestion].map { command in
            page?.pointedAt = items
            defer { page?.pointedAt = nil }
            return ActionItem(
                center.title(of: command, from: window),
                isEnabled: center.canPerform(command, from: window)
            ) { [weak page] in
                page?.pointedAt = items
                center.perform(command, from: page?.view.window)
                page?.pointedAt = nil
            }
        }
    }
}
