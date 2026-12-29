import AppKit
import PurserKit

/// The sheets of other pages that an item leads to. A button without its sheet is not shown.
@MainActor enum AttentionSheets {
    /// Edit First… on a recommendation: the suggestion's id.
    static var editFirst: (@MainActor (_ suggestion: String, AppSession, NSWindow) -> Void)? =
        AccountEditing.editFirst
    /// Review… on split entries to merge: the account, the bank's row and the entries to tick.
    static var merge:
        (
            @MainActor (
                _ account: String, _ row: String, _ entries: [(transaction: String, line: Int)],
                AppSession, NSWindow
            ) -> Void
        )? = review
}

/// A page that shows items of Needs attention.
@MainActor protocol AttentionDeciding: Page {
    /// Nil without a server.
    var decisions: AttentionDecisions? { get }
}

/// What the items' buttons, menus and keys do, wherever a list of them is: on Needs attention and
/// on the Overview.
@MainActor final class AttentionDecisions {
    let model: AttentionModel
    let session: AppSession
    private let navigator: any Navigator
    private weak var page: NSViewController?

    private var window: NSWindow? { page?.viewIfLoaded?.window }

    /// `page` keeps this, and its window is where sheets open.
    init(_ model: AttentionModel, context: PageContext, page: NSViewController) {
        self.model = model
        session = context.session
        navigator = context.navigator
        self.page = page
    }

    // MARK: The list

    /// Answers the list's keys and context menus.
    func serve(_ list: AttentionList) {
        list.table.onReturn = { [weak self, weak list] in
            guard let self, let list else { return false }
            return runDefault(in: list)
        }
        list.table.rowMenu = { [weak self, weak list] row in
            guard let list, list.lines.indices.contains(row), let item = list.lines[row].item
            else { return nil }
            return self?.menu(for: item.id)
        }
    }

    /// The types with their items, as lines.
    var lines: [AttentionList.Line] {
        var lines: [AttentionList.Line] = []
        for section in model.groups {
            lines.append(.heading(section.heading))
            if let message = section.message { lines.append(.message(type: section.id, message)) }
            lines += section.items.map {
                .item(offered($0), isOpen: $0.id == model.openID)
            }
            if section.more > 0 { lines.append(.more(type: section.id, section.more)) }
        }
        return lines
    }

    /// What a question to the agent is about: the open item's row, or its account.
    var agentAnchor: AgentAnchor? {
        guard let item = model.open else { return nil }
        switch item.place {
        case .row(let account, let transaction):
            return AgentAnchor(
                label: item.title,
                anchor: [
                    "kind": "transaction", "transaction_id": .string(transaction),
                    "account_id": .string(account),
                ])
        case .account(let id), .review(let id), .notCleared(let id), .holdings(let id):
            return AgentAnchor(
                label: item.title, anchor: ["kind": "account", "account_id": .string(id)])
        default: return nil
        }
    }

    func makeActions() -> AttentionActions {
        let model = model
        return AttentionActions(
            lastPriceDay: model.lastPriceDay, today: session.today,
            currency: { [weak model] in model?.currency(of: $0.id) ?? Values.unknownCurrency },
            perform: { [weak self] in self?.run($0, on: $1.id) },
            addBankText: { [weak self] text, item in
                self?.write { try await model.addBankText(text, on: item.id) }
            },
            recordPrice: { [weak self] close, symbol, day, item in
                self?.write {
                    try await model.recordPrice(close, of: symbol, on: day, item: item.id)
                }
            },
            confirmSmall: { [weak self] in self?.confirmSmall($0) },
            dismissAll: { [weak self] in self?.dismissAll($0) },
            showMore: { model.showMore($0) }, tryAgain: { model.tryAgain() })
    }

    // MARK: What is offered

    /// The item without what this person may not do, and without what leads to a sheet that is
    /// not built.
    func offered(_ item: AttentionItem) -> AttentionItem {
        let canWrite = session.person?.canWrite ?? true
        return item.keeping { action in
            switch action {
            case .editSchedule: canWrite
            case .editFirst: canWrite && AttentionSheets.editFirst != nil
            case .review: canWrite && AttentionSheets.merge != nil
            case .go, .evidence, .compareAgain, .reviewIndividually: true
            default: canWrite
            }
        }
    }

    private var open: AttentionItem? { model.open.map(offered) }

    /// Return. In an item that first needs something chosen or typed, it goes there.
    private func runDefault(in list: AttentionList) -> Bool {
        guard let open, !open.isBusy else { return false }
        if let button = open.defaultButton {
            run(button.action, on: open.id)
            return true
        }
        return list.focusOpenControl()
    }

    // MARK: Doing it

    func run(_ action: AttentionAction, on id: String) {
        guard let window, let item = model.item(id), !item.isBusy else { return }
        switch action {
        case .undo: undo(id)
        case .find, .settle, .chooseDate, .link, .pick: showSheet(action, on: id, in: window)
        case .skip:
            Task { [model] in
                guard let ask = await model.skipQuestion(id),
                    await Alerts.confirm(
                        ask.question, detail: ask.detail, action: ask.action, undoable: false,
                        in: window)
                else { return }
                write { [model] in try await model.skip(id) }
            }
        case .reject(.counterparty):
            let never = item.actions.first { $0.action == action }?.title ?? "Never…"
            Task {
                guard
                    await Alerts.confirm(
                        "Never suggest this again for \(item.title)?",
                        detail: "Never suggest again also suppresses future patterns for this "
                            + "account and payee. Neither changes bank transactions.",
                        action: never.replacing("…", with: ""), undoable: false, in: window)
                else { return }
                write { [model] in try await model.perform(action, on: id) }
            }
        case .editSchedule:
            if let schedule = model.schedule(of: id) {
                editSchedule(schedule, of: item, in: window)
            }
        case .editFirst: editFirst(item, in: window)
        case .review:
            if let merge = model.merge(id) {
                AttentionSheets.merge?(merge.account, merge.row, merge.entries, session, window)
            }
        case .editEntry:
            if case .row(let account, let transaction)? = item.place {
                AccountEditing.edit(transaction, on: account, in: window)
            }
        case .go(let place): go(place)
        case .menu: break
        case .choose, .reviewIndividually, .compareAgain, .evidence, .noThanks, .leaveDraft:
            // Nothing of these reaches the server.
            Task { [model] in try? await model.perform(action, on: id) }
        default:
            write { [model] in try await model.perform(action, on: id) }
        }
    }

    /// Sends a change. Why it failed is on the item.
    private func write(_ run: @escaping () async throws -> Void) {
        guard let window else { return }
        Task { try? await UndoableWrite.irreversibly(in: window, run) }
    }

    /// A recommendation is edited where the thing it makes is: a split on its row, anything else in
    /// a sheet.
    private func editFirst(_ item: AttentionItem, in window: NSWindow) {
        guard let kind = model.kind(of: item.id), let card = model.suggestion(of: item.id) else {
            return
        }
        switch kind {
        case "split": AttentionSheets.editFirst?(card, session, window)
        case "schedule": editSuggestedSchedule(item, in: window)
        case "trade_rule": editSuggestedTradeRule(item, in: window)
        default: break
        }
    }

    private func editSuggestedTradeRule(_ item: AttentionItem, in window: NSWindow) {
        guard let rule = model.suggestedTradeRule(item.id) else { return }
        SuggestedTradeRuleSheet(rule: rule) { [model] rule in
            try await UndoableWrite.irreversibly(in: window) {
                try await model.create(rule, from: item.id)
            }
        }
        .environment(\.values, session.values)
        .present(in: window)
    }

    private func editSuggestedSchedule(_ item: AttentionItem, in window: NSWindow) {
        guard let today = session.today else { return }
        Task { [model, session] in
            do {
                guard
                    let (schedule, categories) = try await model.suggestedSchedule(
                        item.id, today: today)
                else { return }
                SuggestedScheduleSheet(
                    schedule: schedule, categories: categories, today: today,
                    client: session.client
                ) { schedule in
                    try await UndoableWrite.irreversibly(in: window) {
                        try await model.create(schedule, from: item.id)
                    }
                }
                .environment(\.values, session.values)
                .present(in: window)
            } catch {
                Alerts.show(
                    error, title: "The recommendation could not be opened.", in: window)
            }
        }
    }

    private func editSchedule(_ id: String, of item: AttentionItem, in window: NSWindow) {
        guard let today = session.today else { return }
        Task { [model, session] in
            do {
                let (form, categories) = try await model.scheduleForm(id, today: today)
                ScheduleSheet(
                    form: form, name: item.title, categories: categories, today: today,
                    client: session.client
                ) { form in
                    try await UndoableWrite.irreversibly(in: window) { try await model.save(form) }
                }
                .present(in: window, values: session.values)
            } catch {
                Alerts.show(
                    error, title: "The scheduled transaction could not be opened.", in: window)
            }
        }
    }

    /// The Undo button of an item. Edit › Undo is about typing only (DESIGN.md §6).
    private func undo(_ id: String) { Task { [model] in try? await model.undo(id) } }

    private func confirmSmall(_ section: AttentionSection) {
        write { [model] in _ = try await model.confirmSmall(section.id) }
    }

    private func dismissAll(_ section: AttentionSection) {
        guard let window, let ask = model.dismissAllQuestion(section.id) else { return }
        Task {
            guard
                await Alerts.confirm(
                    ask.question, detail: ask.detail, action: "Dismiss All", undoable: false,
                    in: window)
            else { return }
            write { [model] in try await model.dismissAll(section.id, count: section.count) }
        }
    }

    // MARK: Going there

    func go(_ place: AttentionPlace) {
        switch place {
        case .row(let account, let transaction):
            navigator.go(.account(account, transaction: transaction))
        case .account(let account): navigator.go(.account(account, transaction: nil))
        case .review(let account):
            navigator.go(.register(account, RegisterFilters(needsReview: true)))
        case .notCleared(let account):
            navigator.go(.register(account, RegisterFilters(view: .notCleared)))
        case .holdings: navigator.go(.investments)
        case .search(let text, let account?):
            navigator.go(.register(account, RegisterFilters(search: text)))
        case .search(let text, nil): navigator.go(.transactionsSearch(text))
        case .feedSettings, .connections: SettingsRegistry.open("connections", nil)
        case .rules: SettingsRegistry.open("rules", nil)
        case .schedule(let id): navigator.go(.schedule(id, occurrence: nil))
        }
    }

    // MARK: Menus

    /// Everything an item offers, for its context menu and for Transaction › Decide.
    func menu(for id: String) -> NSMenu? {
        guard let item = model.item(id).map(offered) else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        fill(menu, with: (item.followUp?.buttons ?? []) + item.buttons, on: item)
        if item.canUndo {
            menu.addItem(
                ClosureItem("Undo", isEnabled: !item.isBusy) { [weak self] in self?.undo(id) })
        }
        if !item.menu.isEmpty, !menu.items.isEmpty { menu.addItem(.separator()) }
        fill(menu, with: item.menu, on: item)
        guard let section = model.groups.first(where: { $0.id == item.type }) else { return menu }
        var ofGroup: [NSMenuItem] = []
        if section.bulkCount > 0 {
            ofGroup.append(
                ClosureItem(
                    "Confirm \(section.bulkCount) with Small Differences",
                    isEnabled: !section.isBusy
                ) { [weak self] in self?.confirmSmall(section) })
        }
        if section.canDismissAll {
            ofGroup.append(
                ClosureItem("Dismiss All…", isEnabled: !section.isBusy) { [weak self] in
                    self?.dismissAll(section)
                })
        }
        if !ofGroup.isEmpty, !menu.items.isEmpty { menu.addItem(.separator()) }
        for item in ofGroup { menu.addItem(item) }
        return menu.items.isEmpty ? nil : menu
    }

    private func fill(_ menu: NSMenu, with buttons: [AttentionItem.Button], on item: AttentionItem)
    {
        for button in buttons {
            let isEnabled = button.isEnabled && !item.isBusy
            let entry = ClosureItem(button.title, isEnabled: isEnabled) { [weak self] in
                self?.run(button.action, on: item.id)
            }
            if !button.choices.isEmpty {
                let choices = NSMenu()
                choices.autoenablesItems = false
                fill(choices, with: button.choices, on: item)
                entry.submenu = choices
            }
            menu.addItem(entry)
        }
    }
}

/// A menu item that does one thing.
private final class ClosureItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, isEnabled: Bool, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(press), keyEquivalent: "")
        target = self
        self.isEnabled = isEnabled
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not from a nib") }

    @objc private func press() { run() }
}

/// Transaction › Decide: what the open item offers.
@MainActor
final class AttentionMenu: NSObject, NSMenuDelegate {
    static let shared = AttentionMenu()

    let menu = NSMenu(title: "Decide")

    override init() {
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let window = NSApp?.mainWindow
        let page =
            (window?.windowController as? MainWindowController)?.page
            as? any AttentionDeciding
        // A sheet is a task of its own: what is under it waits.
        guard let page, window?.attachedSheet == nil, let decisions = page.decisions,
            let open = decisions.model.openID, let made = decisions.menu(for: open)
        else {
            menu.addItem(withTitle: "Nothing to Decide", action: nil, keyEquivalent: "")
                .isEnabled = false
            return
        }
        for item in made.items {
            made.removeItem(item)
            menu.addItem(item)
        }
    }
}

extension AttentionDecisions {
    /// The open item's button that a command stands for. Nil when it has none now.
    private func action(of command: CommandID) -> AttentionAction? {
        guard let open, !open.isBusy else { return nil }
        let buttons = open.actions.filter(\.isEnabled)
        switch command {
        case .confirmMatch:
            return buttons.first {
                $0.title == "Confirm Match" || $0.action == .confirmBoth
            }?.action
        case .notThisOne: return buttons.first { $0.title == "Not This One" }?.action
        case .findTransfer: return buttons.first { $0.title == "Find Transfer…" }?.action
        case .editTransaction: return buttons.first { $0.action == .editEntry }?.action
        case .mergeSplitEntries: return buttons.first { $0.action == .review }?.action
        case .goToSchedule:
            return model.linkedSchedule(open.id).map { .go(.schedule($0)) }
        default: return nil
        }
    }

    func canPerform(_ command: CommandID) -> Bool { action(of: command) != nil }

    func perform(_ command: CommandID) {
        if let action = action(of: command), let id = model.openID { run(action, on: id) }
    }
}
