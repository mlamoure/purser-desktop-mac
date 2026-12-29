import AppKit
import PurserKit
import SwiftUI

// What a person can do with a scheduled transaction and with one occurrence of it.

extension BillsPage: CommandHandling {
    func canPerform(_ command: CommandID) -> Bool {
        // Return is this command's key, and belongs to whatever else has the keyboard.
        if command == .editTransaction, view.window?.firstResponder !== table.table { return false }
        return canPerform(command, on: current)
    }

    func commandTitle(_ command: CommandID) -> String? { title(command, on: current) }

    func perform(_ command: CommandID) { perform(command, on: current) }

    private var canWrite: Bool { session.person?.canWrite ?? true }

    private func title(_ command: CommandID, on row: BillsRow?) -> String? {
        switch command {
        case .showOccurrences:
            row.map(isOpen) == true ? "Hide Occurrences" : "Show Occurrences"
        case .editTransaction:
            if case .schedule? = row?.kind { "Edit…" } else { nil }
        default: nil
        }
    }

    func canPerform(_ command: CommandID, on row: BillsRow?) -> Bool {
        switch command {
        case .newSchedule: return canWrite && !model.accounts.isEmpty && session.today != nil
        case .detectSchedules: return canWrite && !isDetecting
        case .viewForecast: return row != nil
        default: break
        }
        switch row?.kind {
        case .schedule(let row):
            let status = row.schedule.status
            return switch command {
            case .showOccurrences: true
            case .editTransaction: canWrite && !row.schedule.isEnded && session.today != nil
            case .pauseSchedule: canWrite && status == "active"
            case .resumeSchedule: canWrite && status == "paused"
            case .endSchedule: canWrite && !row.schedule.isEnded
            default: false
            }
        case .occurrence(let occurrence, let row):
            guard canWrite, occurrence.isExpected else { return false }
            return switch command {
            case .editTransaction, .enterOccurrence, .overrideOccurrence, .updateEvidence,
                .skipOccurrence:
                true
            case .recordStatement: row.paysCard
            case .resetOccurrence: occurrence.isPinned
            default: false
            }
        default: return false
        }
    }

    func perform(_ command: CommandID, on row: BillsRow?) {
        guard canPerform(command, on: row) else { return }
        switch command {
        case .newSchedule: return showForm(nil)
        case .detectSchedules: return detect()
        case .viewForecast:
            // At 30 days whatever the account opens with, as on the web.
            if let id = row?.accountID {
                context.navigator.go(.register(id, RegisterFilters(), forecast: 30))
            }
            return
        default: break
        }
        guard let row, let schedule = row.schedule else { return }
        if let occurrence = row.occurrence {
            perform(command, on: occurrence, in: row)
        } else {
            perform(command, on: schedule, in: row)
        }
    }

    private func perform(_ command: CommandID, on schedule: ScheduleRow, in row: BillsRow) {
        switch command {
        case .showOccurrences: toggle(row)
        case .editTransaction: showForm(row)
        case .pauseSchedule: change { try await $0.change(schedule.schedule, .pause) }
        case .resumeSchedule: change { try await $0.change(schedule.schedule, .resume) }
        case .endSchedule:
            ask("End \(row.cells.name)?", "This is permanent; history stays.", "End") {
                try await $0.change(schedule.schedule, .end)
            }
        default: break
        }
    }

    private func perform(_ command: CommandID, on occurrence: Occurrence, in row: BillsRow) {
        switch command {
        case .editTransaction, .overrideOccurrence: table.beginEditing(row.id)
        case .enterOccurrence:
            change { [weak self] model in
                if try await model.enter(occurrence) {
                    self?.say("Waiting for review of the proposed match.")
                }
            }
        case .recordStatement: showStatement(occurrence, row)
        case .updateEvidence: showEvidence(occurrence, row)
        case .resetOccurrence: change { try await $0.reset(occurrence) }
        case .skipOccurrence:
            ask("Skip \(row.cells.name)?", "This occurrence will not come back.", "Skip") {
                try await $0.skip(occurrence)
            }
        default: break
        }
    }

    // MARK: Changes

    /// Makes a change that no one call takes back, and says why when it is refused.
    private func change(_ work: @escaping (BillsModel) async throws -> Void) {
        guard let window = view.window else { return }
        say(nil)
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
        _ question: String, _ detail: String, _ action: String,
        then work: @escaping (BillsModel) async throws -> Void
    ) {
        guard let window = view.window else { return }
        Task {
            let isSure = await Alerts.confirm(
                question, detail: detail, action: action, undoable: false, in: window)
            if isSure { change(work) }
        }
    }

    private func detect() {
        isDetecting = true
        change { [weak self] model in
            defer { self?.isDetecting = false }
            let words = try await model.detect()
            self?.say(words)
        }
    }

    // MARK: The menu of a row

    func menu(for rows: [BillsRow]) -> NSMenu? {
        guard rows.count == 1, let row = rows.first else { return nil }
        let groups: [[CommandID]] =
            switch row.kind {
            case .account: [[.viewForecast]]
            case .schedule:
                [
                    [.showOccurrences],
                    [.editTransaction, .pauseSchedule, .resumeSchedule, .endSchedule],
                    [.viewForecast],
                ]
            case .occurrence(let occurrence, _) where occurrence.isExpected:
                [
                    [
                        .enterOccurrence, .overrideOccurrence, .recordStatement, .updateEvidence,
                        .resetOccurrence,
                    ], [.skipOccurrence],
                ]
            default: []
            }
        let menu = NSMenu()
        for group in groups {
            // As on the web, a row offers only what it can do.
            let items = group.filter { canPerform($0, on: row) }.map { command in
                BillsMenuItem(
                    title(command, on: row) ?? CommandTable.commands[command]?.title ?? "",
                    help: Self.help[command]
                ) { [weak self] in self?.perform(command, on: row) }
            }
            if !items.isEmpty, !menu.items.isEmpty { menu.addItem(.separator()) }
            items.forEach(menu.addItem)
        }
        return menu.items.isEmpty ? nil : menu
    }

    private static let help: [CommandID: String] = [
        .recordStatement: "Record the card statement balance this payment pays",
        .resetOccurrence:
            "Undo your override — the rule's date, name and estimate come back",
        .skipOccurrence: "Skip this occurrence — it will not come back",
    ]

    // MARK: Override, in the row

    func overrideEditors(_ row: BillsRow) -> RowEditors? {
        guard case .occurrence(let occurrence, let schedule) = row.kind,
            canPerform(.overrideOccurrence, on: row), let today = session.today
        else { return nil }
        let date = DateField(value: occurrence.date, today: today, values: values)
        date.setAccessibilityLabel("Date")
        let amount = AmountField(
            value: row.money, currency: schedule.schedule.currency, values: values)
        amount.setAccessibilityLabel("Amount")
        return RowEditors(cells: ["name": date, "amount": amount]) { [weak self] in
            if let problem = date.problem { throw FieldProblem("date", problem) }
            if let problem = amount.problem { throw FieldProblem("amount", problem) }
            if amount.value == nil, row.money != nil {
                throw FieldProblem("amount", "Enter an amount.")
            }
            var form = OccurrenceOverride(occurrence)
            form.date = date.value
            form.amount = schedule.isOtherSide ? amount.value?.negated : amount.value
            guard let self, let request = form.request else { return }
            say(nil)
            if let window = view.window {
                try await UndoableWrite.irreversibly(in: window) { [model] in
                    try await model.send(request)
                }
            }
        }
    }

    // MARK: Sheets

    private func showForm(_ row: BillsRow?) {
        guard let window = view.window, let today = session.today else { return }
        let form =
            row?.schedule.map {
                ScheduleForm(accounts: model.accounts, existing: $0.schedule, today: today)
            } ?? model.newForm(today: today, on: current?.accountID)
        ScheduleSheet(
            form: form, name: row?.cells.name, categories: model.categories, today: today,
            client: session.client
        ) { [weak self] form in
            guard let self else { return }
            var saved: Schedule.ID?
            try await UndoableWrite.irreversibly(in: window) { [model] in
                saved = try await model.save(form)
            }
            say(nil)
            if row == nil, let saved { select(made: saved) }
        }
        .present(in: window, values: values)
    }

    private func showStatement(_ occurrence: Occurrence, _ row: BillsRow) {
        guard let window = view.window, let today = session.today else { return }
        StatementSheet(
            form: StatementForm(occurrence), today: today,
            currency: row.schedule?.schedule.currency ?? "USD", save: save(in: window)
        )
        .environment(\.values, values)
        .present(in: window)
    }

    private func showEvidence(_ occurrence: Occurrence, _ row: BillsRow) {
        guard let window = view.window, let today = session.today else { return }
        EvidenceSheet(
            form: EvidenceForm(
                occurrence, today: today, isOtherSide: row.schedule?.isOtherSide == true),
            occurrence: occurrence, today: today,
            currency: row.schedule?.schedule.currency ?? "USD", save: save(in: window)
        )
        .environment(\.values, values)
        .present(in: window)
    }

    private func save(in window: NSWindow) -> (APIRequest) async throws -> Void {
        { [model] request in
            try await UndoableWrite.irreversibly(in: window) { try await model.send(request) }
        }
    }

    // MARK: Space

    /// What a row's own line has no room for.
    func preview(_ row: BillsRow) {
        var lines: [String] = []
        if let certainty = row.occurrence?.certainty {
            lines = values.details(
                certainty, currency: row.schedule?.schedule.currency ?? "USD",
                isOtherSide: row.schedule?.isOtherSide == true)
        } else if case .schedule(let schedule) = row.kind {
            lines = [row.cells.amountHelp, schedule.schedule.memo].compactMap(\.self)
                .filter { !$0.isEmpty }
        }
        guard !lines.isEmpty else { return NSSound.beep() }
        let title = [row.cells.name, row.occurrence == nil ? "" : row.cells.repeats]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        let details = NSHostingController(rootView: BillsDetails(title: title, lines: lines))
        table.showPreview(details, for: row.id)
    }
}

/// An item of a row's menu. It acts on the row it was made for, selected or not.
private final class BillsMenuItem: NSMenuItem {
    private let act: () -> Void

    init(_ title: String, help: String?, act: @escaping () -> Void) {
        self.act = act
        super.init(title: title, action: #selector(choose), keyEquivalent: "")
        target = self
        toolTip = help
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not from a nib") }

    @objc private func choose() { act() }
}
