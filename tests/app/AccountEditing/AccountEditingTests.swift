import AppKit
import SwiftUI
import Synchronization
import Testing

@testable import PurserKit

/// Changing rows on an account's page, in a window that is never put on the screen. What asks in a
/// sheet or an alert is tested in a test machine.
@MainActor @Suite(.serialized) struct AccountEditingTests {
    private final class Window: Navigator {
        var opened: [Route] = []
        func go(_ route: Route) {}
        func openInNewWindow(_ route: Route) { opened.append(route) }
        func openInNewTab(_ route: Route) {}
        func search(for text: String) {}
        func pageChanged() {}
    }

    private let backend = SyntheticBackend(rows: 6_000)
    private let session: AppSession
    private let navigator = Window()

    init() async {
        session = AppSession(household: backend)
        session.start()
        await wait("the session") {
            session.today != nil && !session.accounts.isEmpty && session.person != nil
        }
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        #expect(await happens(isTrue), what)
    }

    private func open(_ name: String? = nil) async throws -> (AccountPage, AccountEditing, NSWindow)
    {
        let account = session.accounts.first {
            name == nil ? $0.connection != nil : $0.name == name
        }
        let id = try #require(account?.id)
        session.preferences.removeObject(forKey: "table.register.\(id)")
        let page = AccountPage(
            route: .account(id, transaction: nil),
            context: PageContext(session: session, navigator: navigator))
        // The app's own, which has a say in where Tab goes.
        let window = MainWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 800), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = page
        window.setContentSize(NSSize(width: 1000, height: 800))
        window.layoutIfNeeded()
        await wait("the rows") { page.table.rows.loaded.isEmpty == false }
        window.layoutIfNeeded()
        return (page, try #require(page.editing), window)
    }

    private func item(_ name: String, _ status: String? = nil, on page: AccountPage) throws
        -> RegisterItem
    {
        try #require(
            page.table.rows.loaded.first {
                ($0.row.payee ?? $0.row.description ?? "").contains(name)
                    && (status == nil || $0.row.status == status)
            }, "\(name)")
    }

    private func row(_ id: String, _ page: AccountPage) -> RegisterItem? {
        page.table.rows.loaded.first { $0.row.id == id && $0.line == nil }
    }

    /// Another window, person or agent changes a row; then the lists are read again.
    private func changeElsewhere(_ id: String, _ changes: [String: JSONValue]) throws {
        let before = try #require(backend.handler(of: "/transactions"))
        backend.answer("/transactions") { request in
            let answer = try before(request)
            guard request.method == "GET" else { return answer }
            let page = try Coding.decoder.decode(JSONValue.self, from: answer.body)
            let rows = (page["items"]?.elements ?? []).map {
                $0["id"] == .string(id) ? $0.with(changes) : $0
            }
            return try .synthetic(page.with(["items": .array(rows)]))
        }
        session.reads?.refresh("/transactions")
    }

    @Test func aRowChangedElsewhereSaysWhatItWas() async throws {
        let (page, _, window) = try await open()
        defer { window.close() }
        let old = try #require(page.table.rows.loaded.first { $0.row.void == nil })
        try changeElsewhere(old.row.id, ["amount": "-77.7700"])
        let payee = try #require(page.table.columnsByID["payee"])
        await wait("the old amount") {
            row(old.row.id, page).flatMap { payee.cell($0).secondary }?
                .hasPrefix("was \(old.words.amount)") == true
        }
        let now = try #require(row(old.row.id, page))
        #expect(now.words.amount == "-$77.77")
        #expect(payee.cell(now).help?.hasPrefix("was ") == true)
        #expect(page.table.spoken?(now).contains(", was \(old.words.amount)") == true)
        await wait("it goes with the glow") {
            row(old.row.id, page).map { payee.cell($0).secondary?.hasPrefix("was ") != true }
                == true
        }
    }

    private func select(_ item: RegisterItem, _ page: AccountPage, _ window: NSWindow) {
        page.table.select(item.id, scroll: true)
        window.makeFirstResponder(page.table.table)
        window.layoutIfNeeded()
    }

    private func views<V: NSView>(_ type: V.Type, in view: NSView?) -> [V] {
        guard let view else { return [] }
        return (view as? V).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
    }

    private func field(_ label: String, in window: NSWindow) -> NSTextField? {
        views(NSTextField.self, in: window.contentView).first {
            $0.isEditable && $0.accessibilityLabel() == label
        }
    }

    private func type(_ text: String, in field: NSTextField?, _ window: NSWindow) throws {
        let field = try #require(field)
        window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    // MARK: Fields

    @Test func aRowIsEditedWhereItStands() async throws {
        let (page, editing, window) = try await open()
        let hardware = try item("Wingtip Hardware", on: page)
        select(hardware, page, window)
        #expect(editing.canPerform(.editTransaction))
        editing.perform(.editTransaction)
        window.layoutIfNeeded()
        #expect(page.table.isEditing && !editing.canPerform(.newTransaction))
        #expect(!views(DateField.self, in: window.contentView).isEmpty)
        for label in ["Payee", "Category or account", "Amount", "Memo"] {
            #expect(field(label, in: window) != nil, "\(label)")
        }
        // Under the row's other fields, and as wide as they are together.
        #expect(try #require(field("Memo", in: window)).frame.width > 400)
        try type("-39.40", in: field("Amount", in: window), window)
        try type("Paint", in: field("Memo", in: window), window)
        // What another device changes does not take away what is typed.
        page.model?.onContext?()
        #expect(field("Memo", in: window)?.stringValue == "Paint")
        page.table.saveEdit()
        await wait("the row is saved") {
            row(hardware.id, page)?.row.memo == "Paint" && !page.table.isEditing
        }
        #expect(row(hardware.id, page)?.row.amount == Money("-39.40"))
        #expect(window.undoManager?.canUndo != true, "no change here is taken back exactly")
    }

    @Test func aRowTheBankStillHoldsHasItsCategoryOnly() async throws {
        let (page, editing, window) = try await open()
        select(try item("Tailspin Transit", on: page), page, window)
        editing.perform(.category)
        #expect(page.table.isEditing)
        #expect(field("Category or account", in: window) != nil)
        #expect(field("Amount", in: window) == nil && field("Memo", in: window) == nil)
        page.table.cancelEdit()
        #expect(!editing.canPerform(.delete), "only a manual transaction is deleted")
    }

    @Test func aFieldThatIsWrongKeepsTheRowOpen() async throws {
        let (page, editing, window) = try await open()
        select(try item("Wingtip Hardware", on: page), page, window)
        editing.perform(.editTransaction)
        try type("0", in: field("Amount", in: window), window)
        page.table.saveEdit()
        try await Task.sleep(for: .milliseconds(100))
        #expect(page.table.isEditing)
        #expect(field("Amount", in: window)?.stringValue.contains("0") == true)
        page.table.cancelEdit()
    }

    @Test(arguments: [nil, "Everyday Checking"]) func aNewRowIsTypedAtTheTop(
        _ account: String?
    ) async throws {
        let (page, editing, window) = try await open(account)
        let count = page.table.table.numberOfRows
        #expect(editing.canPerform(.newTransaction))
        editing.perform(.newTransaction)
        window.layoutIfNeeded()
        #expect(page.table.isEditing && page.table.table.numberOfRows == count + 1)
        let payee = try #require(field("Payee", in: window) as? PayeeField)
        #expect(payee.currentEditor() != nil, "typing starts at the payee")
        guard account == nil else { return page.table.cancelEdit() }
        try type("Fourth Coffee", in: payee, window)
        let category = try #require(field("Category or account", in: window) as? CategoryField)
        category.value = "expenses.food.coffee"
        category.onChange?(category.value)
        try type("4.75", in: field("Amount", in: window), window)
        page.table.saveEdit()
        await wait("the row is there and selected") {
            page.selectedRows.first?.row.payee == "Fourth Coffee" && !page.table.isEditing
        }
        #expect(
            editing.notes.notice?.words
                == "Saved. It counts from its date and remains not cleared until it matches.")
    }

    /// Undo is a button of the line that says the change, and a request of its own.
    @Test func aPostedRowsOldCategoryIsOfferedAboveTheRows() async throws {
        let (page, editing, window) = try await open()
        defer { window.close() }
        let patched = keep("/transactions/{id}") { try .synthetic(["id": "t9"]) }
        let coffee = try item("Contoso Coffee", "posted", on: page)
        let old = coffee.row.categoryValue
        func choose(_ value: String) async throws {
            select(coffee, page, window)
            editing.perform(.category)
            let field = try #require(
                field("Category or account", in: window) as? CategoryField)
            field.value = value
            field.onChange?(value)
            page.table.saveEdit()
            await wait("it is saved") { !page.table.isEditing }
        }
        try await choose("expenses.taxes")
        #expect(
            editing.notes.notice?.words
                == "\(coffee.words.name) · Changed from \(coffee.words.category)")
        #expect(window.undoManager?.canUndo != true, "a saved change has no Command-Z step")
        Spoken.start()
        let button = "Undo: back to \(coffee.words.category)"
        await wait("the button is there") {
            window.layoutIfNeeded()
            return Spoken.all(in: window.contentView).contains { $0.label == button }
        }
        editing.undoNoted()
        await wait("the line goes with the change") { editing.notes.notice == nil }
        #expect(patched.all.compactMap { $0["category"] } == ["expenses.taxes", .string(old)])
    }

    @Test func aSmallerWindowStillShowsTheWholeRow() async throws {
        let (page, editing, window) = try await open()
        select(try item("Wingtip Hardware", on: page), page, window)
        editing.perform(.editTransaction)
        window.setContentSize(NSSize(width: 560, height: 560))
        window.layoutIfNeeded()
        let table = page.table.table
        // It may be wider than the window, never higher than what is shown.
        let row = table.rect(ofRow: table.selectedRow)
        let visible = table.visibleRect
        #expect(row.minY >= visible.minY && row.maxY <= visible.maxY, "\(row) in \(visible)")
        page.table.cancelEdit()

        editing.perform(.newTransaction)
        window.layoutIfNeeded()
        let words = try #require(
            views(NSTextField.self, in: window.contentView).first {
                $0.stringValue.hasPrefix("The manual transaction counts")
            })
        func needed() -> CGFloat {
            words.sizeThatFits(NSSize(width: words.frame.width, height: .infinity)).height
        }
        await wait("the row holds both lines of the words") {
            window.layoutIfNeeded()
            let shown = words.convert(words.bounds, to: table)
            return shown.height > 20 && shown.height >= needed() - 1
                && shown.maxY <= table.rect(ofRow: 0).maxY
        }
        page.table.cancelEdit()
    }

    @Test func aNewRowIsTypedWithTheKeyboardOnly() async throws {
        let (page, editing, window) = try await open()
        editing.perform(.newTransaction)
        window.layoutIfNeeded()
        func press(_ text: String, _ code: UInt16 = 0) async throws {
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: text,
                charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)
            window.sendEvent(try #require(event))
            try await Task.sleep(for: .milliseconds(10))
        }
        for (label, text) in [
            ("Payee", "Fourth Coffee"), ("Category or account", "Coffee (Food & drink)"),
            ("Amount", "4.75"),
        ] {
            #expect(field(label, in: window)?.currentEditor() != nil, "\(label)")
            for letter in text { try await press(String(letter)) }
            try await press("\t", 48)
        }
        // Money goes out unless the arrow keys say otherwise.
        #expect(window.firstResponder === (try direction(in: window)))
        try await press("\t", 48)
        #expect(field("Memo", in: window)?.currentEditor() != nil, "the memo comes last")
        try await press("\r", 36)
        try await press("\r", 36)
        await wait("the row is there and selected") {
            page.selectedRows.first?.row.payee == "Fourth Coffee" && !page.table.isEditing
        }
        #expect(page.table.rows.loaded.count { $0.row.payee == "Fourth Coffee" } == 1)
    }

    @Test func aRefusedSaveSaysWhyAndKeepsTheFields() async throws {
        let (page, editing, window) = try await open()
        editing.perform(.newTransaction)
        window.layoutIfNeeded()
        try type("Fourth Coffee", in: field("Payee", in: window), window)
        let category = try #require(field("Category or account", in: window) as? CategoryField)
        // Synthetic mode refuses what was not recorded, as this category.
        category.value = "expenses.dining.coffee"
        category.onChange?(category.value)
        try type("4.75", in: field("Amount", in: window), window)
        page.table.saveEdit()
        await wait("the reason") { page.table.session?.problem.isHidden == false }
        window.layoutIfNeeded()
        let problem = try #require(page.table.session?.problem)
        #expect(!problem.stringValue.isEmpty && problem.frame.width > 100)
        let line = page.table.table.rect(ofRow: 0)
        let shown = problem.convert(problem.bounds, to: page.table.table)
        #expect(line.contains(shown), "the reason has its place in the row")
        #expect(page.table.session?.isSaving == false)
        #expect(field("Payee", in: window)?.stringValue == "Fourth Coffee")
        page.table.cancelEdit()
    }

    @Test func theWindowMayCloseWhileARowIsSent() async throws {
        let gate = DispatchSemaphore(value: 0)
        let sent = Mutex<[JSONValue]>.Box()
        let before = try #require(backend.handler(of: "/transactions"))
        backend.answer("/transactions") { request in
            if request.method != "GET" {
                sent.value.withLock { $0.append(.null) }
                gate.wait()
            }
            return try before(request)
        }
        weak var gone: AccountPage?
        weak var table: TableController<RegisterItem>?
        do {
            let (page, editing, window) = try await open()
            (gone, table) = (page, page.table)
            editing.perform(.newTransaction)
            window.layoutIfNeeded()
            try type("Fourth Coffee", in: field("Payee", in: window), window)
            let category = try #require(
                field("Category or account", in: window) as? CategoryField)
            category.value = "expenses.food.coffee"
            category.onChange?(category.value)
            try type("4.75", in: field("Amount", in: window), window)
            page.table.saveEdit()
            await wait("it is sent") { sent.all.count == 1 }
            window.contentViewController = nil
            window.close()
        }
        await wait("the page is released") { gone == nil }
        gate.signal()
        await wait("the save has ended") { table == nil }
    }

    /// A row that the filters leave out is looked for, which takes two answers of the server.
    @Test func aRowThatIsSelectedMeanwhileStaysSelected() async throws {
        let (page, _, window) = try await open()
        let model = try #require(page.model)
        let hardware = try item("Wingtip Hardware", on: page)
        model.search("Northwind")
        model.filters.search = "Northwind"
        await wait("the search") {
            !page.table.rows.loaded.isEmpty
                && page.table.rows.loaded.allSatisfy { $0.words.name.contains("Northwind") }
        }
        let gate = DispatchSemaphore(value: 0)
        let asked = Mutex<[JSONValue]>.Box()
        let before = try #require(backend.handler(of: "/transactions/{id}"))
        backend.answer("/transactions/{id}") { request in
            asked.value.withLock { $0.append(.null) }
            gate.wait()
            return try before(request)
        }
        page.reveal(hardware.row.id, on: hardware.row.date, account: model.id)
        await wait("it is looked for") { asked.all.count == 1 }
        page.table.table.selectRowIndexes([1], byExtendingSelection: false)
        let chosen = page.selectedRows.map(\.id)
        gate.signal()
        try await Task.sleep(for: .milliseconds(700))
        #expect(chosen.count == 1 && page.selectedRows.map(\.id) == chosen)
        #expect(model.filters.search == "Northwind")
        _ = window
    }

    // MARK: What is sent

    /// Every write to a path, kept from the server. Reads of the path go on as they were.
    private func keep(_ path: String, _ answer: @escaping @Sendable () throws -> APIAnswer)
        -> Mutex<[JSONValue]>.Box
    {
        let sent = Mutex<[JSONValue]>.Box()
        let before = backend.handler(of: path)
        backend.answer(path) { request in
            if request.method == "GET" {
                guard let before else { throw SyntheticRefusal.unanswered(request) }
                return try before(request)
            }
            var body = JSONValue.null
            if case .json(let json) = request.body { body = json }
            sent.value.withLock { $0.append(body) }
            return try answer()
        }
        return sent
    }

    private func typeNew(
        _ payee: String, _ category: String, _ amount: String, in window: NSWindow
    ) throws {
        window.layoutIfNeeded()
        try type(payee, in: field("Payee", in: window), window)
        let picker = try #require(field("Category or account", in: window) as? CategoryField)
        picker.value = category
        picker.onChange?(category)
        try type(amount, in: field("Amount", in: window), window)
    }

    private func direction(in window: NSWindow) throws -> NSSegmentedControl {
        try #require(
            views(NSSegmentedControl.self, in: window.contentView).first {
                $0.accessibilityLabel() == "Direction"
            })
    }

    private func choose(_ segment: Int, in control: NSSegmentedControl) {
        control.selectedSegment = segment
        control.sendAction(control.action, to: control.target)
    }

    @Test func anAmountWithoutASignIsMoneyOut() async throws {
        let sent = keep("/transactions") {
            throw PurserError.refused(
                status: 422, code: nil, message: "Kept.", retryAfter: nil)
        }
        let (page, editing, window) = try await open()
        editing.perform(.newTransaction)
        try typeNew("Northwind Grocers", "expenses.food.groceries", "38.40", in: window)
        page.table.saveEdit()
        await wait("the write") { !sent.all.isEmpty }
        #expect(sent.all.map { $0["amount"] } == ["-38.40"])
        page.table.cancelEdit()
    }

    @Test func aDepositIsChosenNotTyped() async throws {
        let sent = keep("/transactions") {
            throw PurserError.refused(
                status: 422, code: nil, message: "Kept.", retryAfter: nil)
        }
        let (page, editing, window) = try await open()
        editing.perform(.newTransaction)
        try typeNew("Example Payroll", "income.salary", "-38.40", in: window)
        page.table.saveEdit()
        await wait("what is wrong") { page.table.session?.problem.isHidden == false }
        #expect(sent.all.isEmpty, "a sign is not how the direction is given")
        let control = try direction(in: window)
        #expect((0..<2).map { control.label(forSegment: $0) } == ["Money Out", "Money In"])
        #expect(control.selectedSegment == 0)
        try type("38.40", in: field("Amount", in: window), window)
        choose(1, in: control)
        page.table.saveEdit()
        await wait("the write") { !sent.all.isEmpty }
        #expect(sent.all.map { $0["amount"] } == ["38.40"])
        page.table.cancelEdit()
    }

    @Test(arguments: [0, 1]) func aTransferGoesTheWayThatIsChosen(_ segment: Int) async throws {
        let sent = keep("/transactions/transfer") {
            throw PurserError.refused(
                status: 422, code: nil, message: "Kept.", retryAfter: nil)
        }
        let (page, editing, window) = try await open()
        let own = try #require(page.model?.account?.path)
        editing.perform(.newTransaction)
        try typeNew("", "[assets.savings]", "25.00", in: window)
        choose(segment, in: try direction(in: window))
        page.table.saveEdit()
        await wait("the write") { !sent.all.isEmpty }
        let body = try #require(sent.all.first)
        #expect(body["amount"] == "25.00")
        #expect(body["from_account"] == .string(segment == 0 ? own : "assets.savings"))
        #expect(body["to_account"] == .string(segment == 0 ? "assets.savings" : own))
        page.table.cancelEdit()
    }

    @Test func aNewRowWhoseAnswerWasLostIsNotSentAgainByReturn() async throws {
        let sent = keep("/transactions") { throw PurserError.unreachable("timed out") }
        let (page, editing, window) = try await open()
        var doubts: [SaveDoubt] = []
        var answer = DoubtAnswer.keepEditing
        editing.askAboutDoubt = {
            doubts.append($0)
            defer { answer = .keepEditing }
            return answer
        }
        editing.perform(.newTransaction)
        try typeNew("Northwind Grocers", "expenses.food.groceries", "38.40", in: window)
        for count in 1...2 {
            page.table.saveEdit()
            await wait("it is asked") {
                doubts.count == count && page.table.session?.isSaving == false
            }
        }
        #expect(sent.all.count == 1)
        #expect(doubts.allSatisfy { $0.found == nil })
        // The button that says so sends it once more, and its answer is lost as well.
        answer = .saveAgain
        page.table.saveEdit()
        await wait("it is asked again") {
            doubts.count == 4 && page.table.session?.isSaving == false
        }
        #expect(sent.all.count == 2 && page.table.isEditing)
        page.table.cancelEdit()
    }

    /// Showing it closes nothing: it may be an older one just like it.
    @Test func aRowThatMayBeTheLostOneIsShownBesideTheFields() async throws {
        let (page, editing, window) = try await open()
        let saved = try #require(backend.handler(of: "/transactions"))
        backend.answer("/transactions") { request in
            let answer = try saved(request)
            if request.method != "GET" { throw PurserError.unreadable("cut off") }
            return answer
        }
        var doubts: [SaveDoubt] = []
        editing.askAboutDoubt = {
            doubts.append($0)
            return .show
        }
        editing.perform(.newTransaction)
        try typeNew("Fourth Coffee", "expenses.food.coffee", "4.75", in: window)
        page.table.saveEdit()
        await wait("the row is shown") { !navigator.opened.isEmpty }
        let found = try #require(doubts.first?.found)
        #expect(
            navigator.opened == [.account(try #require(page.model?.id), transaction: found.id)])
        await wait("the save ended") { page.table.session?.isSaving == false }
        #expect(field("Payee", in: window)?.stringValue == "Fourth Coffee")
        #expect(doubts.count == 1)
        page.table.cancelEdit()
        #expect(doubts.first?.detail.contains("Fourth Coffee · -$4.75, added") == true)
    }

    @Test func returnKeepsTheFieldsOfARowInDoubt() throws {
        let alert = DoubtAnswer.alert(
            for: SaveDoubt(
                found: .init(id: "t1", date: LedgerDay("2026-12-27")!), detail: "Lost."))
        #expect(
            alert.buttons.map(\.title) == ["Keep Editing", "Show in New Window", "Save Again"])
        #expect(alert.buttons.map(\.keyEquivalent) == ["\r", "", ""])
    }

    /// The person links no row, and the server then wants the new category reviewed.
    @Test(arguments: [true, false]) func aTransferThatWouldUndoAMatchIsReviewedAfterThePicker(
        _ agrees: Bool
    ) async throws {
        let (page, editing, window) = try await open()
        defer { window.close() }
        backend.answer("/matching/transfer-partners") { _ in
            try .synthetic([
                "window_days": 5,
                "rows": [
                    [
                        "id": "t7", "date": "2026-12-20", "amount": "6.4500", "payee": nil,
                        "description": "ONLINE TRANSFER", "days_apart": 1,
                    ]
                ],
            ])
        }
        let patched = keep("/transactions/{id}") {
            throw PurserError.refused(
                status: 422, code: nil, message: "this edit would undo a match", retryAfter: nil)
        }
        let previewed = keep("/transactions/{id}/edit-preview") {
            try .synthetic([
                "preview_token": "token-1", "affected": [], "deltas": [],
                "remove_matches": [
                    ["id": "m1", "kind": "transfer_match", "transaction_ids": ["t1"]]
                ],
            ])
        }
        let applied = keep("/transactions/{id}/edit-apply") {
            try .synthetic(["edit_id": "e1", "transaction_id": "t1"])
        }
        var shown: [String] = []
        editing.presentSheet = { sheet in
            if let picker = sheet as? RowPickerSheet {
                shown.append("picker")
                try? await picker.answer(.none)
            } else if let review = sheet as? ReviewSheet {
                shown.append("review")
                if agrees { try? await review.apply() }
            }
        }
        select(try item("Contoso Coffee", on: page), page, window)
        editing.perform(.category)
        let category = try #require(field("Category or account", in: window) as? CategoryField)
        category.value = "[assets.savings]"
        category.onChange?(category.value)
        page.table.saveEdit()
        await wait("both are shown") { shown.count == 2 }
        await wait("it ended") { page.table.session?.isSaving != true }
        #expect(shown == ["picker", "review"])
        #expect(patched.all.count == 1 && previewed.all.count == 1)
        #expect(applied.all.count == (agrees ? 1 : 0))
        #expect(page.table.isEditing != agrees, "what was not saved stays open")
        #expect(
            editing.notes.notice?.undo?.title == (agrees ? "Undo Edit" : nil),
            "a reviewed edit is taken back by name")
        page.table.cancelEdit()
    }

    /// An occurrence, which only the Upcoming view lists.
    private func planned(_ name: String, _ page: AccountPage) async throws -> RegisterItem {
        let account = try #require(page.model?.id)
        let rows = try await PurserClient(backend).get(
            .get("/transactions", query: [("account", account), ("status", "upcoming")]),
            as: RegisterPage.self)
        return RegisterItem(
            try #require(rows.items.first { $0.payee == name }), canWrite: true,
            in: try #require(page.model?.context))
    }

    @Test func aCommandPressedTwiceIsSentOnce() async throws {
        let sent = keep("/expected/{id}/enter") { try .synthetic(["status": "pending"]) }
        let (page, editing, window) = try await open()
        defer { window.close() }
        let workshop = try await planned("Cedar Workshops", page)
        editing.perform(.enterOccurrence, on: workshop)
        editing.perform(.enterOccurrence, on: workshop)
        await wait("the write") { !sent.all.isEmpty }
        try await Task.sleep(for: .milliseconds(300))
        #expect(sent.all.count == 1)
    }

    @Test func aQuestionToTheAIHoldsUpNoSave() async throws {
        let asked = Mutex<[JSONValue]>.Box()
        // The answer comes only once the save was sent.
        let answer = DispatchSemaphore(value: 0)
        backend.answer("/categorize/ask") { _ in
            asked.value.withLock { $0.append(.null) }
            answer.wait()
            return try .synthetic(["results": []])
        }
        let sent = keep("/expected/{id}/enter") { try .synthetic(["status": "pending"]) }
        let (page, editing, window) = try await open()
        defer { window.close() }
        let coffee = try item("Contoso Coffee", on: page)
        let workshop = try await planned("Cedar Workshops", page)
        await wait("a model") { editing.canPerform(.sendToAI, on: coffee) }
        editing.perform(.sendToAI, on: coffee)
        editing.perform(.sendToAI, on: coffee)
        await wait("it is asked") { !asked.all.isEmpty }
        editing.perform(.enterOccurrence, on: workshop)
        await wait("the write") { !sent.all.isEmpty }
        // A second question would be asked after the first one's answer.
        for _ in 0..<2 { answer.signal() }
        try await Task.sleep(for: .milliseconds(300))
        #expect(asked.all.count == 1)
    }

    // MARK: Splits

    @Test func whatIsLeftToAssignIsReadInANarrowWindow() async throws {
        let (page, editing, window) = try await open()
        select(try item("Northwind Grocers", on: page), page, window)
        editing.perform(.split)
        await wait("its lines") { page.table.isEditing }
        window.layoutIfNeeded()
        let lines = try #require(views(SplitLinesView.self, in: window.contentView).first)
        let left = try #require(
            views(NSTextField.self, in: lines).first {
                $0.stringValue.hasPrefix("Left to assign")
            })
        let height = lines.frame.height
        for width in [560, 1000] {
            window.setContentSize(NSSize(width: width, height: 700))
            await wait("it fits at \(width)") {
                window.layoutIfNeeded()
                return left.frame.width >= left.fittingSize.width
                    && lines.frame.height == lines.fittingSize.height
            }
            #expect((lines.frame.height > height) == (width == 560))
            for button in views(NSButton.self, in: lines) {
                #expect(!button.frame.intersects(left.frame), "\(button.title)")
            }
        }
        page.table.cancelEdit()
    }

    @Test func aSplitIsSavedWhenItsLinesAddUp() async throws {
        let (page, editing, window) = try await open()
        let grocer = try item("Northwind Grocers", on: page)
        select(grocer, page, window)
        editing.perform(.split)
        await wait("its lines") { page.table.isEditing }
        window.layoutIfNeeded()
        func lines() -> SplitLinesView? { views(SplitLinesView.self, in: window.contentView).first }
        func button(_ title: String) -> NSButton? {
            views(NSButton.self, in: lines()).first { $0.title == title }
        }
        #expect(lines()?.draft.lines.count == 2)
        #expect(button("Save Split")?.isEnabled == false)
        button("Add Line")?.performClick(nil)
        window.layoutIfNeeded()
        let amounts = views(AmountField.self, in: lines())
        let categories = views(CategoryField.self, in: lines())
        #expect(amounts.count == 3 && categories.count == 3)
        for (place, (category, amount)) in [
            ("expenses.food.groceries", "-50.00"), ("expenses.shopping", "-20.00"),
            ("expenses.food.coffee", "-14.12"),
        ].enumerated() {
            categories[place].value = category
            categories[place].onChange?(category)
            try type(amount, in: amounts[place], window)
        }
        window.makeFirstResponder(button("Save Split"))
        #expect(lines()?.draft.problem == nil)
        #expect(button("Save Split")?.isEnabled == true)
        button("Save Split")?.performClick(nil)
        await wait("the split") { row(grocer.id, page)?.row.splitLines == 3 }
        #expect(editing.canPerform(.removeSplit, on: try #require(row(grocer.id, page))))
    }

    // MARK: Links

    @Test func aLinkToAChangeShowsTheRowsHistory() async throws {
        let (page, _, _) = try await open()
        let coffee = try item("Contoso Coffee", on: page)
        var shown: [String] = []
        page.whenShown(coffee.row.id) { shown.append($0.row.id) }
        #expect(shown.isEmpty, "the row is not selected yet")
        page.table.select(coffee.id, scroll: true)
        await wait("the row") { shown == [coffee.row.id] }
        page.table.select(try item("Coho Vineyard", on: page).id, scroll: true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(shown.count == 1, "a link is followed once")
    }

    // MARK: Recommendations and menus

    @Test func aRecommendationIsAChipWithItsPopover() async throws {
        let (page, editing, window) = try await open()
        let paid = try item("CDR 0042", on: page)
        await wait("the match") { editing.chip(for: paid) != nil }
        #expect(editing.preview(of: paid) != nil)
        select(paid, page, window)
        #expect(editing.canPerform(.confirmMatch) && editing.canPerform(.notThisOne))
        for name in ["Example Warehouse", "Example Online Debit"] {
            let other = try item(name, "posted", on: page)
            #expect(editing.chip(for: other) != nil && editing.preview(of: other) != nil)
        }
        let plain = try item("Contoso Coffee", on: page)
        #expect(editing.chip(for: plain) == nil && editing.preview(of: plain) == nil)
        select(plain, page, window)
        #expect(!editing.canPerform(.confirmMatch))
    }

    @Test func aRowsMenuHasWhatTheRowOffers() async throws {
        let (page, editing, _) = try await open()
        func titles(_ item: RegisterItem) -> [String] {
            editing.menu(for: [item]).map(\.title).filter { !$0.isEmpty }
        }
        let manual = titles(try item("Coho Vineyard", on: page))
        #expect(manual.contains("Edit") && manual.contains("Delete"))
        #expect(!manual.contains("Void…") && !manual.contains("Skip"))
        let posted = titles(try item("Contoso Coffee", on: page))
        #expect(posted.contains("Void…") && !posted.contains("Delete"))
        #expect(posted.contains("Ask About Selection…") && posted.contains("Add to Question"))
        #expect(page.pointedAt == nil)
    }

    @Test(arguments: [true, false])
    func theAIIsAskedOnlyWhereAModelIsSetUp(_ isSetUp: Bool) async throws {
        backend.answer("/categorize/status") { _ in
            .synthetic(
                try Coding.encoder.encode([
                    "configured": JSONValue.bool(isSetUp), "remaining_today": .null,
                ]))
        }
        let (page, editing, window) = try await open()
        let row = try item("Contoso Coffee", on: page)
        select(row, page, window)
        await wait("the menu") {
            editing.menu(for: [row]).first { $0.title.contains("AI") }?.isEnabled == isSetUp
        }
        #expect(editing.canPerform(.sendToAI) == isSetUp)
    }
}

extension Mutex where Value == [JSONValue] {
    /// A list that the server's side of a test writes and the test reads.
    fileprivate final class Box: Sendable {
        let value = Mutex<[JSONValue]>([])
        var all: [JSONValue] { value.withLock { $0 } }
    }
}
