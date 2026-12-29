import AppKit
import PurserKit
import SwiftUI

/// What a person can change in a list of transactions, and how each change is asked for. The server
/// calls are all `RegisterEditor`'s. A saved change is corrected by changing it again: ⌘Z is about
/// typing only (DESIGN.md §6).
@MainActor
final class AccountEditing: CommandHandling {
    /// Nil once its window has closed: what a change would have done on the page then is not done.
    private(set) weak var page: (any EditingPage)?
    let table: TableController<RegisterItem>
    let session: AppSession
    private let navigator: any Navigator
    private var watching: Task<Void, Never>?
    let notes = EditNotes()

    /// The split whose lines open in place of the row's own fields.
    private struct OpenSplit {
        let row: String
        let draft: SplitDraft
        /// The recommendation the lines are of.
        let card: RecommendedSplit?
    }
    private var openSplit: OpenSplit?
    private weak var lines: SplitLinesView?
    /// The changes that a command began and that are not over: a second press is dropped here. In
    /// the window's queue it would only wait, and be sent after the first.
    private var underway: Set<String> = []
    /// Asks about a new row whose answer was lost. A test answers for the person.
    lazy var askAboutDoubt: @MainActor (SaveDoubt) async -> DoubtAnswer = { [weak self] in
        guard let window = self?.window else { return .keepEditing }
        return await DoubtAnswer.ask($0, in: window)
    }
    /// Shows a sheet and waits until it has gone. A test answers for the person.
    lazy var presentSheet: @MainActor (any View) async -> Void = { [weak self] in
        await self?.presentInWindow($0)
    }
    /// What the next new row starts with: a duplicate, of a row on this account.
    private var copied: (fields: RowFields, editor: RegisterEditor)?

    init(_ page: any EditingPage) {
        self.page = page
        table = page.table
        session = page.session
        navigator = page.context.navigator
        page.onRecommendations = { [weak page] in page?.drawRows() }
        let (table, session) = (table, session)
        table.show(column: AgentPin.columnID, session.agent.pins.hasTransactions)
        watching = Task { [weak page] in
            for await pins in Observations({ session.agent.pins }).dropFirst() {
                table.show(column: AgentPin.columnID, pins.hasTransactions)
                page?.drawRows()
            }
        }
    }

    deinit { watching?.cancel() }

    func editor(of item: RegisterItem) -> RegisterEditor? { page?.editor(of: item.row) }
    private var values: Values { session.values }
    var window: NSWindow? { page?.view.window }

    // MARK: Fields in the row

    /// The fields that open on a line, or nil. A split's line opens its split, which is not here.
    func editors(for item: RegisterItem) -> RowEditors? {
        guard item.line == nil, let today = session.today else { return nil }
        if item.row.id == RegisterItem.draftID { return newEditors(today: today) }
        guard let editor = editor(of: item) else { return nil }
        if let openSplit, openSplit.row == item.row.id { return splitEditors(openSplit, item) }
        let offers = editor.offers(item.row)
        guard offers.edit != nil || offers.category else { return nil }
        let editing = RowEditing(item.row, editor: editor)
        let form = RowForm(
            editing.fields, today: today, currency: item.context.currency, values: values,
            payees: editor.payees(of: item.row), lockedCategory: !offers.category,
            lockedAmount: !editing.editsAmount
        ) { editor.categories(for: item.row, moneyIn: $0) }
        var cells = form.cells
        // A bank row that is still pending has nothing but its category to change.
        if !editing.editsFields { cells = cells.filter { $0.key == "category" } }
        return RowEditors(cells: cells, secondLine: editing.editsFields ? form.secondLine : nil) {
            [weak self] in
            try form.check()
            editing.fields = form.fields
            try await self?.finish(item) {
                try await editing.save()
            } withoutPartner: {
                try await editing.saveWithoutPartner()
            } apply: {
                try await editing.apply($0)
            }
        }
    }

    private func newEditors(today: LedgerDay) -> RowEditors? {
        let new = NewRowEditing(
            copied?.fields ?? RowFields(date: today), editor: copied?.editor ?? page?.newEditor)
        let accounts = page?.accountEditors
        guard let payees = new.editor?.payees() ?? accounts?.payees else { return nil }
        let form = RowForm(
            new.fields, today: today, currency: new.editor?.currency ?? "USD", values: values,
            payees: payees, isNew: true
        ) {
            new.editor?.categories(moneyIn: $0) ?? accounts?.categories(moneyIn: $0) ?? .init()
        }
        let secondLine = form.secondLine
        _ = form.show(hint: new.hint)
        let showHint = { [weak self, weak form] in
            if form?.show(hint: new.hint) == true { self?.table.editorResized() }
        }
        form.onChange = {
            new.fields = $0
            showHint()
        }
        var cells = form.cells
        var account: CategoryField?
        if let accounts {
            let field = CategoryField(value: new.editor?.account, list: accounts.choices)
            field.placeholderString = "Choose an account"
            field.setAccessibilityLabel("Account")
            field.onChange = { [weak form] id in
                new.editor = id.flatMap(accounts.editor(forNewOn:))
                form?.move(
                    currency: new.editor?.currency ?? "USD",
                    payees: new.editor?.payees() ?? accounts.payees)
                showHint()
            }
            cells["account"] = field
            account = field
        }
        return RowEditors(
            cells: cells, first: account == nil ? nil : "account", secondLine: secondLine
        ) { [weak self] in
            if let problem = account?.problem { throw FieldProblem("", problem) }
            if new.editor == nil { throw RowProblem.account }
            try form.check()
            new.fields = form.fields
            new.hidesPlans = self?.page?.hidesPlans == true
            account?.isLocked = true
            defer { account?.isLocked = false }
            try await self?.add(new)
        }
    }

    private func add(_ new: NewRowEditing) async throws {
        var saved: NewRowEditing.Saved?
        try await write { saved = try await new.save() }
        while case .doubt(let doubt)? = saved {
            switch (await askAboutDoubt(doubt), doubt.found) {
            case (.saveAgain, _): try await write { saved = try await new.saveAgain() }
            case (.show, let row?):
                // Beside this window: the new row may not be saved, and its fields stay open.
                if let account = new.account {
                    navigator.openInNewWindow(.account(account, transaction: row.id))
                }
                throw CancellationError()
            default: throw CancellationError()
            }
        }
        guard case .done(let row)? = saved else { return }
        note(row.notice)
        table.table.deselectAll(nil)
        page?.reveal(row.id, on: row.date, account: row.account)
    }

    private func splitEditors(_ split: OpenSplit, _ item: RegisterItem) -> RowEditors? {
        guard let editor = editor(of: item) else { return nil }
        let row = item.row
        let currency = item.context.currency
        let isPosted = split.draft.isSaved && row.status == "posted"
        let view = SplitLinesView(
            split.draft, currency: currency, values: values,
            takesDifference: row.status == "pending" || row.scheduleID != nil
                || editor.offers(row).delete,
            actions: .init(
                categories: {
                    editor.categories(
                        moneyIn: row.isMoneyIn, includesClosed: isPosted,
                        ownAccount: row.splitAccountPath ?? row.accountPath)
                },
                state: { editor.state(of: $0) },
                backing: { try await editor.backing($0, of: row) },
                release: { [weak self] in self?.release($0, of: item) },
                save: { [weak self] in self?.table.saveEdit() },
                resized: { [weak self] in self?.table.editorResized() }))
        lines = view
        // The row's own cells stay to be read: only a posted split's amount changes with its lines.
        let name = RowNote(labelWithString: "Split")
        var cells: [String: NSView] = ["category": name]
        if isPosted {
            let total = AmountField(value: split.draft.total, currency: currency, values: values)
            total.setAccessibilityLabel("Transaction amount")
            total.onChange = { [weak view] in view?.setTotal($0) }
            cells["amount"] = total
        }
        return RowEditors(cells: cells, secondLine: view) { [weak self] in
            if let problem = view.draft.problem { throw FieldProblem("", problem) }
            guard let self else { return }
            if let card = split.card {
                try await write { try await editor.decide(card, .edited(view.draft), of: row) }
            } else {
                try await finish(item) { try await editor.save(view.draft, of: row) }
            }
        }
    }

    // MARK: Opening them

    /// A duplicate starts on the account of its original.
    func beginNew(_ copied: (fields: RowFields, editor: RegisterEditor)? = nil) {
        guard let page, page.canAdd, let today = session.today,
            let draft = page.item(.draft(on: today))
        else { return }
        // The field has to be seen, also by who does not look at the accounts.
        if page.accountEditors != nil { table.show(column: "account", true) }
        let hasAccount = (copied?.editor ?? page.newEditor) != nil
        self.copied = copied
        table.beginDraft(draft, at: hasAccount ? "payee" : "account")
        self.copied = nil
    }

    /// Opens the lines of a row's split, or those a recommended one would have.
    func beginSplit(_ item: RegisterItem, of card: RecommendedSplit? = nil) {
        guard let editor = editor(of: item), !table.isEditing else { return }
        run("The split did not load.") { [weak self] in
            let draft =
                if let card { try await editor.split(of: card, item.row) } else {
                    try await editor.split(item.row)
                }
            guard let self, !table.isEditing else { return }
            openSplit = OpenSplit(row: item.row.id, draft: draft, card: card)
            table.preview?.close()
            table.select(item.row.id, scroll: true)
            table.beginEditing(item.row.id)
            openSplit = nil
            if let field = lines?.firstField { window?.makeFirstResponder(field) }
        }
    }

    /// Goes to a row and opens its fields.
    static func edit(_ transaction: String, on account: String, in window: NSWindow) {
        go(to: transaction, on: account, in: window) { $0.perform(.editTransaction, on: $1) }
    }

    private static func go(
        to transaction: String, on account: String, in window: NSWindow,
        _ act: @escaping (AccountEditing, RegisterItem) -> Void
    ) {
        guard let controller = window.windowController as? MainWindowController else { return }
        controller.go(.account(account, transaction: transaction))
        guard let page = controller.page as? AccountPage else { return }
        page.whenShown(transaction) { [weak page] item in
            if let editing = page?.editing { act(editing, item) }
        }
    }

    /// Opens a recommended split's lines on its row, from another page.
    static func editFirst(_ suggestion: String, _ session: AppSession, _ window: NSWindow) {
        struct Card: Decodable {
            struct Draft: Decodable {
                let account, transaction: String

                enum CodingKeys: String, CodingKey {
                    case account
                    case transaction = "transaction_id"
                }
            }
            let draft: Draft
        }
        struct Account: Decodable { let id, path: String }
        guard let client = session.client else { return }
        Task {
            do {
                let draft = try await client.get(.get("/suggestions/\(suggestion)"), as: Card.self)
                    .draft
                let accounts = try await client.get(.get("/accounts"), as: [Account].self)
                guard let account = accounts.first(where: { $0.path == draft.account })
                else { return }
                go(to: draft.transaction, on: account.id, in: window) { editing, item in
                    let found = editing.editor(of: item)?.recommendations(item.row) ?? []
                    for case .split(let card) in found where card.id == suggestion {
                        editing.beginSplit(item, of: card)
                    }
                }
            } catch { Alerts.show(error, title: "The split did not load.", in: window) }
        }
    }

    /// Return or a double click on a line that has no fields of its own.
    func open(_ item: RegisterItem) {
        let row = item.row
        guard let editor = editor(of: item) else { return page?.showDetails(of: item) ?? () }
        let offers = editor.offers(row)
        if item.line != nil, editor.canWrite,
            row.splitAccountPath == nil || !row.splitBrief.isEmpty,
            offers.openSplit || offers.split
        {
            beginSplit(item)
        } else if offers.occurrence {
            perform(.overrideOccurrence, on: item)
        } else if let lock = offers.lock {
            show(lock, of: item)
        } else {
            page?.showDetails(of: item)
        }
    }

    private func show(_ lock: CategoryLock, of item: RegisterItem) {
        let offers = editor(of: item)?.offers(item.row)
        let command: CommandID? =
            offers?.unmerge != nil
            ? .unmerge
            : offers?.reverseValueChange == true
                ? .undoValueChange : offers?.restore == true ? .restoreTransaction : nil
        popover(
            LockPopover(
                lock: lock,
                action: command.map { id in
                    (
                        title: CommandTable.commands[id]?.title ?? "",
                        run: { [weak self] in
                            self?.table.preview?.close()
                            self?.perform(id, on: item)
                        }
                    )
                }), on: item)
    }

    private func release(_ release: SplitLineState.Release, of item: RegisterItem) {
        guard let editor = editor(of: item), let window else { return }
        run("The line was not changed.") { [weak self] in
            if case .unmerge(_, _, let question) = release, let ask = release.ask {
                guard
                    await Alerts.confirm(
                        ask, detail: question, action: release.title, undoable: false, in: window)
                else { return }
            }
            try await self?.write { try await editor.release(release, of: item.row) }
            // The lines are others now.
            self?.table.cancelEdit()
            self?.beginSplit(item)
        }
    }

    // MARK: Saving

    /// Sends a change after those before it.
    func write(_ work: @escaping () async throws -> Void) async throws {
        guard let window else { throw CancellationError() }
        try await UndoableWrite.irreversibly(in: window, work)
        notes.forget()
    }

    /// Runs a change and says why it failed. While one with the same `once` runs, it does nothing.
    func run(
        _ title: String?, once: String? = nil, _ work: @escaping () async throws -> Void
    ) {
        guard let window else { return }
        if let once, !underway.insert(once).inserted { return }
        Task { [weak self] in
            defer { if let once { self?.underway.remove(once) } }
            do { try await work() } catch is CancellationError {
            } catch let stale as StaleEdit { await self?.offerReload(stale) } catch {
                Alerts.show(error, title: title, in: window)
            }
        }
    }

    /// Saves, and asks what the server wants to be asked. Throws `CancellationError` when the
    /// person goes back to the fields.
    func finish(
        _ item: RegisterItem, _ save: @escaping () async throws -> RegisterEditor.Saved,
        withoutPartner: (() async throws -> RegisterEditor.Saved)? = nil,
        apply: ((PostedReview) async throws -> EditNotice)? = nil
    ) async throws {
        do {
            switch try await saved(save) {
            case .done(let notice, let change):
                note(change)
                if let notice { say(notice, on: item) }
            case .review(let review): try await ask(review, item, apply)
            case .partners(let found, let target):
                try await ask(found, target, item, withoutPartner ?? save, apply)
            }
        } catch let stale as StaleEdit {
            await offerReload(stale)
            throw CancellationError()
        }
    }

    /// An answer that only asks something has changed nothing, so ⌘Z keeps its steps.
    private func saved(_ save: @escaping () async throws -> RegisterEditor.Saved) async throws
        -> RegisterEditor.Saved
    {
        struct OnlyAsked: Error {}
        var answer: RegisterEditor.Saved?
        do {
            try await write {
                let saved = try await save()
                answer = saved
                if case .done = saved { return }
                throw OnlyAsked()
            }
        } catch is OnlyAsked {}
        guard let answer else { throw CancellationError() }
        return answer
    }

    private func ask(
        _ review: PostedReview, _ item: RegisterItem,
        _ apply: ((PostedReview) async throws -> EditNotice)?
    ) async throws {
        guard let editor = editor(of: item) else { return }
        let apply = apply ?? { try await editor.apply($0) }
        var outcome: Result<EditNotice?, any Error> = .failure(CancellationError())
        await present(
            ReviewSheet(review: review) { [weak self] in
                do {
                    var edit: EditNotice?
                    try await self?.write { edit = try await apply(review) }
                    outcome = .success(edit)
                } catch let error where error is StaleEdit || error is MemoNotSaved {
                    // The sheet has nothing more to offer.
                    outcome = .failure(error)
                }
            })
        if case .failure(let error as MemoNotSaved) = outcome { note(error.edit) }
        note(try outcome.get())
    }

    private func ask(
        _ found: TransferPartners, _ target: String, _ item: RegisterItem,
        _ withoutPartner: @escaping () async throws -> RegisterEditor.Saved,
        _ apply: ((PostedReview) async throws -> EditNotice)?
    ) async throws {
        guard let editor = editor(of: item) else { return }
        let picker = editor.picker(found, target: target, of: item.row)
        var isDone = false
        var opensRule = false
        var unlinked: RegisterEditor.Saved?
        await present(
            RowPickerSheet(picker: picker) { [weak self] answer in
                guard let self else { return }
                switch answer {
                case .chosen, .adjust:
                    var rule: String?
                    try await write { rule = try await editor.link(item.row, toPartner: picker) }
                    opensRule = answer == .adjust && rule != nil
                case .none: unlinked = try await saved(withoutPartner)
                case .reject: return
                }
                isDone = true
            })
        guard isDone else { throw CancellationError() }
        // Making it a transfer may undo a match, which is not saved before it is reviewed.
        switch unlinked {
        case .review(let review): try await ask(review, item, apply)
        case .done(_, let change): note(change)
        default: break
        }
        if opensRule { SettingsRegistry.open("rules", nil) }
    }

    private func offerReload(_ stale: StaleEdit) async {
        guard let window,
            await Alerts.confirm(
                "This transaction changed on the server.", detail: stale.sentence,
                action: "Reload Register", undoable: true, in: window)
        else { return }
        // Once the save that found it out has ended.
        Task { [table, weak page] in
            table.cancelEdit()
            page?.readAgain(stale.now.map { ($0.id, $0.date) })
        }
    }

    // MARK: Showing

    func present(_ sheet: some View) async { await presentSheet(sheet) }

    private func presentInWindow(_ sheet: some View) async {
        guard let window else { return }
        await withCheckedContinuation { done in
            sheet.environment(\.values, values).present(in: window) { done.resume() }
        }
    }

    func popover(_ content: some View, on item: RegisterItem) {
        let shown = NSHostingController(rootView: content.environment(\.values, values))
        shown.sizingOptions = [.preferredContentSize]
        table.showPreview(shown, for: item.id)
    }

    /// Says beside the row what it does not show.
    func say(_ words: String, on item: RegisterItem) {
        AccessibilityNotification.Announcement(words).post()
        // Once the row's fields have gone.
        Task { [weak self] in self?.popover(NoticePopover(words: words), on: item) }
    }

    func offer(_ question: RegisterEditor.BankTextQuestion?, on item: RegisterItem) {
        guard let question, let editor = editor(of: item) else { return }
        popover(
            BankTextPopover(text: question.text) { [weak self] text in
                try await self?.write { try await editor.add(text, to: question) }
                self?.say(question.done(text), on: item)
            } close: { [weak self] in
                self?.table.preview?.close()
            }, on: item)
    }

    // MARK: Recommendations

    func chip(for item: RegisterItem) -> NSView? {
        guard item.line == nil,
            let recommendation = editor(of: item)?.recommendations(item.row).first
        else { return nil }
        let words = item.words
        let spoken = RecommendationCard(recommendation, of: item.row, in: item.context)
            .spoken(in: item.context)
        return RecommendationChip(
            recommendation, category: words.isUncategorized ? nil : words.category, spoken: spoken
        ) { [weak self] in self?.page?.showDetails(of: item) }
    }

    /// The popover of a chip, or nil for a row without one.
    func preview(of item: RegisterItem) -> NSViewController? {
        guard item.line == nil, let editor = editor(of: item) else { return nil }
        let found = editor.recommendations(item.row)
        guard !found.isEmpty else { return nil }
        let content = NSHostingController(
            rootView: RecommendationPopover(
                recommendations: found, row: item.row, context: item.context,
                canWrite: editor.canWrite
            ) { [weak self] in try await self?.decide($0, $1, on: item) }
            .environment(\.values, values))
        content.sizingOptions = [.preferredContentSize]
        return content
    }

    /// Answers a recommendation. Throws when the server refused it.
    func decide(
        _ recommendation: Recommendation, _ choice: RecommendationPopover.Choice,
        on item: RegisterItem
    ) async throws {
        guard let editor = editor(of: item) else { return }
        let row = item.row
        switch (recommendation, choice) {
        case (.match(let match), .accept):
            var question: RegisterEditor.BankTextQuestion?
            try await write { question = try await editor.confirm(match) }
            table.preview?.close()
            offer(question, on: item)
        case (.match(let match), _):
            try await write { try await editor.reject(match) }
            table.preview?.close()
        case (.transfer(let pair), .accept):
            table.preview?.close()
            await link(pair, of: item)
        case (.transfer(let pair), _):
            try await write { try await editor.reject(pair) }
            table.preview?.close()
        case (.split(let split), .editFirst): beginSplit(item, of: split)
        case (.split(let split), .never):
            guard let window,
                await Alerts.confirm(
                    "Never suggest this again for \(item.words.name)?",
                    detail: Recommendation.neverHelp, action: "Never for This Payee",
                    undoable: false, in: window)
            else { return }
            try await write { try await editor.decide(split, .never, of: row) }
            table.preview?.close()
        case (.split(let split), _):
            let decision: RegisterEditor.SplitDecision =
                choice == .accept ? .accept : choice == .snooze ? .snooze : .reject
            try await write { try await editor.decide(split, decision, of: row) }
            table.preview?.close()
        }
    }

    private func link(_ pair: TransferPair, of item: RegisterItem) async {
        guard let editor = editor(of: item) else { return }
        let card = RecommendationCard(.transfer(pair), of: item.row, in: item.context)
        var opensRule = false
        await present(
            LinkTransferSheet(link: editor.linkModel(pair), subtitle: card.subtitle) {
                [weak self] options, adjusts in
                var rule: String?
                try await self?.write { rule = try await editor.link(pair, options) }
                opensRule = adjusts && rule != nil
            })
        if opensRule { SettingsRegistry.open("rules", nil) }
    }
}

extension RegisterItem {
    /// The line a new row is typed in.
    static let draftID = "new"
}
