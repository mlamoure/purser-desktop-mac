import AppKit
import Synchronization
import Testing

@testable import PurserKit

/// Changing rows of any account and entering a new one, in a window that is never put on the
/// screen. What each change does is tested on the account's page, whose editor it is.
@MainActor @Suite(.serialized) struct TransactionsEditingTests {
    private final class Window: Navigator {
        var went: [Route] = []
        func go(_ route: Route) { went.append(route) }
        func openInNewWindow(_ route: Route) { went.append(route) }
        func openInNewTab(_ route: Route) {}
        func search(for text: String) {}
        func pageChanged() {}
    }

    private final class Sent: Sendable {
        private let value = Mutex<[JSONValue]>([])
        func add(_ body: JSONValue) { value.withLock { $0.append(body) } }
        var all: [JSONValue] { value.withLock { $0 } }
    }

    private let backend = SyntheticBackend(rows: 600)
    private let session: AppSession
    private let navigator = Window()

    init() async throws {
        session = AppSession(
            connect: ConnectFlow(store: MemoryStore(), openURL: { _ in }), synthetic: backend)
        session.start()
        await wait("the session") {
            session.today != nil && !session.accounts.isEmpty && session.person != nil
        }
    }

    private func wait(_ what: Comment, until isTrue: () -> Bool) async {
        #expect(await happens(isTrue), what)
    }

    private func account(_ name: String) throws -> String {
        try #require(session.accounts.first { $0.name == name }?.id)
    }

    private func open(_ filters: TransactionFilters = TransactionFilters()) async
        -> (TransactionsPage, NSWindow)
    {
        let page = TransactionsPage(
            route: .transactions(matching: filters),
            context: PageContext(session: session, navigator: navigator))
        let window = show(page)
        await wait("the rows") { page.table.rows.loaded.isEmpty == false }
        window.layoutIfNeeded()
        return (page, window)
    }

    private func show(_ page: any Page) -> NSWindow {
        let window = MainWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 800), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = page
        window.setContentSize(NSSize(width: 1000, height: 800))
        window.layoutIfNeeded()
        return window
    }

    private func select(
        _ page: TransactionRowsPage, _ window: NSWindow, _ matches: (RegisterItem) -> Bool
    ) throws -> RegisterItem {
        let found = page.table.rows.loaded.first(where: matches)
        let item = try #require(found)
        page.table.select(item.id, scroll: true)
        window.makeFirstResponder(page.table.table)
        window.layoutIfNeeded()
        return item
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

    private func says(_ words: String, in window: NSWindow) -> Bool {
        views(NSTextField.self, in: window.contentView).contains {
            !$0.isHiddenOrHasHiddenAncestor && $0.stringValue.hasPrefix(words)
        }
    }

    private func type(_ text: String, in field: NSTextField?, _ window: NSWindow) throws {
        let field = try #require(field)
        window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    private func typeCoffee(in window: NSWindow) throws {
        try type("Fourth Coffee", in: field("Payee", in: window), window)
        let category = try #require(field("Category or account", in: window) as? CategoryField)
        category.value = "expenses.food.coffee"
        category.onChange?(category.value)
        try type("4.75", in: field("Amount", in: window), window)
    }

    /// Keeps what is written to a path, and refuses it.
    private func refuse(_ path: String) -> Sent {
        let sent = Sent()
        let before = backend.handler(of: path)
        backend.answer(path) { request in
            if request.method == "GET", let before { return try before(request) }
            if case .json(let body) = request.body { sent.add(body) }
            throw PurserError.refused(status: 422, code: nil, message: "Kept.", retryAfter: nil)
        }
        return sent
    }

    // MARK: A new row

    @Test func aNewRowAsksForItsAccountFirst() async throws {
        let sent = refuse("/transactions")
        let (page, window) = await open()
        #expect(page.canPerform(.newTransaction))
        page.perform(.newTransaction)
        window.layoutIfNeeded()
        let account = try #require(field("Account", in: window) as? CategoryField)
        #expect(account.value == nil && account.currentEditor() != nil, "typing starts there")
        #expect(says("Choose the account the transaction belongs to.", in: window))
        // Tab goes on to the row's other fields, from the left.
        page.table.moveInEditor(backwards: false)
        page.table.moveInEditor(backwards: false)
        #expect(field("Payee", in: window)?.currentEditor() != nil)

        try typeCoffee(in: window)
        page.table.saveEdit()
        await wait("the save ended") { page.table.session?.isSaving == false }
        #expect(sent.all.isEmpty && page.table.isEditing, "it is not saved without an account")
        #expect(page.table.session?.problem.stringValue.contains("Choose the account") == true)

        // What was typed stays, and goes to the account that is chosen.
        try type("Savings", in: account, window)
        #expect(says("The manual transaction counts from its date.", in: window))
        #expect(field("Payee", in: window)?.stringValue == "Fourth Coffee")
        page.table.saveEdit()
        await wait("it is sent") { sent.all.count == 1 }
        #expect(sent.all.first?["account"] == "assets.savings")
        #expect(sent.all.first?["amount"] == "-4.75")
        await wait("the save ended") { page.table.session?.isSaving == false }
        page.table.cancelEdit()
        #expect(!page.table.isEditing)
    }

    /// With the keys themselves, as the window gets them. The system's date field has three stops.
    @Test func theKeyboardGoesFromTheAccountThroughEveryField() async throws {
        let (page, window) = await open()
        page.perform(.newTransaction)
        window.layoutIfNeeded()
        let scrolled = page.table.scrollView.contentView.bounds.minY
        var labels: [String] = []
        for _ in 0..<9 {
            try press("\t", 48, in: window)
            labels.append(focused(in: window))
            guard ["Date", MoneyDirection.label].contains(labels.last) else { continue }
            // Neither takes letters, which must not find a row in the table instead.
            let (before, row) = (window.firstResponder, page.table.table.selectedRow)
            for letter in ["F", "o"] { try press(letter, 3, in: window) }
            #expect(window.firstResponder === before && page.table.table.selectedRow == row)
        }
        #expect(
            labels == [
                "Date", "Date", "Date", "Payee", "Category or account", "Amount",
                MoneyDirection.label, "Memo", "Account",
            ])
        #expect(page.table.scrollView.contentView.bounds.minY == scrolled)
    }

    private func press(_ characters: String, _ code: UInt16, in window: NSWindow) throws {
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        window.firstResponder?.keyDown(with: event)
    }

    private func focused(in window: NSWindow) -> String {
        let now = window.firstResponder
        let view = (now as? NSText)?.delegate as? NSView ?? now as? NSView
        return view?.accessibilityLabel() ?? String(describing: now)
    }

    @Test func aTextThatIsNoAccountIsNotSaved() async throws {
        let sent = refuse("/transactions")
        let (page, window) = await open()
        page.perform(.newTransaction)
        window.layoutIfNeeded()
        try typeCoffee(in: window)
        try type("Nowhere", in: field("Account", in: window), window)
        page.table.saveEdit()
        await wait("the save ended") { page.table.session?.isSaving == false }
        #expect(
            page.table.session?.problem.stringValue == "Choose an account from the list.")
        #expect(sent.all.isEmpty)
        page.table.cancelEdit()
    }

    /// The register of the one account the synthetic server keeps new rows of.
    @Test func theAccountOfTheFilterIsChosenAndTheNewRowSelected() async throws {
        let id = try account("Joint Checking")
        let (page, window) = await open(TransactionFilters(account: id))
        page.perform(.newTransaction)
        window.layoutIfNeeded()
        #expect((field("Account", in: window) as? CategoryField)?.value == id)
        #expect(field("Payee", in: window)?.currentEditor() != nil, "the account is known")
        try typeCoffee(in: window)
        page.table.saveEdit()
        await wait("the row is there and selected") {
            page.selectedRows.first?.row.payee == "Fourth Coffee" && !page.table.isEditing
        }
        #expect(page.model?.unseen == nil)
        #expect(window.undoManager?.canUndo != true)
    }

    @Test func aRowThatTheListLeavesOutIsSaidToBeSaved() async throws {
        let (page, window) = await open()
        page.perform(.newTransaction)
        window.layoutIfNeeded()
        try type("Joint Checking", in: field("Account", in: window), window)
        try typeCoffee(in: window)
        page.table.saveEdit()
        await wait("it is said") { page.model?.unseen != nil }
        #expect(page.model?.unseen?.account == (try account("Joint Checking")))
        #expect(!page.table.isEditing && page.selectedRows.isEmpty)
        // One line says that it is saved, what it waits for and where it is.
        Spoken.start()
        var said: [String] = []
        _ = await happens {
            window.layoutIfNeeded()
            said = Spoken.texts(in: window.contentView).filter { $0.contains("Saved.") }
            return said.count == 1
        }
        #expect(
            said.count == 1
                && said.first?.contains("until it matches. The rows shown here") == true,
            "\(said)")
    }

    /// Holds back what is written to a path until the gate opens.
    private func hold(_ path: String, _ gate: DispatchSemaphore) -> Sent {
        let sent = Sent()
        let before = backend.handler(of: path)
        backend.answer(path) { request in
            if request.method != "GET" {
                if case .json(let body) = request.body { sent.add(body) }
                gate.wait()
            }
            guard let before else { throw SyntheticRefusal.unanswered(request) }
            return try before(request)
        }
        return sent
    }

    @Test func theAccountStaysWhileTheRowIsSent() async throws {
        let gate = DispatchSemaphore(value: 0)
        let sent = hold("/transactions", gate)
        let (page, window) = await open()
        page.perform(.newTransaction)
        window.layoutIfNeeded()
        try type("Joint Checking", in: field("Account", in: window), window)
        try typeCoffee(in: window)
        page.table.saveEdit()
        await wait("it is sent") { sent.all.count == 1 }
        let account = try #require(field("Account", in: window) as? CategoryField)
        try type("Savings", in: account, window)
        #expect(account.value == (try self.account("Joint Checking")), "it is locked")
        gate.signal()
        await wait("it is said") { page.model?.unseen != nil }
        #expect(page.model?.unseen?.account == (try self.account("Joint Checking")))
    }

    @Test func theWindowMayCloseWhileARowIsSent() async throws {
        let gate = DispatchSemaphore(value: 0)
        let sent = hold("/transactions", gate)
        weak var gone: TransactionsPage?
        weak var table: TableController<RegisterItem>?
        do {
            let (page, window) = await open()
            (gone, table) = (page, page.table)
            page.perform(.newTransaction)
            window.layoutIfNeeded()
            try type("Joint Checking", in: field("Account", in: window), window)
            try typeCoffee(in: window)
            page.table.saveEdit()
            await wait("it is sent") { sent.all.count == 1 }
            window.contentViewController = nil
            window.close()
        }
        await wait("the page is released") { gone == nil }
        gate.signal()
        await wait("the save has ended") { table == nil }
    }

    /// The row that was saved comes into the list late.
    @Test func aRowThatIsSelectedMeanwhileStaysSelected() async throws {
        let (other, _) = await open()
        other.model?.read(200..<400)
        await wait("the next page") { other.table.rows.loaded.count > 300 }
        let late = try #require(other.table.rows.loaded.last { $0.line == nil })
        let (page, window) = await open()
        #expect(!page.table.rows.loaded.contains { $0.id == late.id })
        for opens in [false, true] {
            // The person's own way to a row, or the fields of the one that is selected already.
            page.table.table.selectRowIndexes([4], byExtendingSelection: false)
            page.reveal(late.row.id, on: late.row.date, account: try account("Savings"))
            if opens {
                page.perform(.editTransaction)
                #expect(page.table.isEditing)
                page.table.cancelEdit()
            } else {
                page.table.table.selectRowIndexes([5], byExtendingSelection: false)
            }
            let chosen = page.selectedRows.map(\.id)
            #expect(chosen.count == 1)
            page.model?.tryAgain()
            await wait("the list") { page.table.rows.loaded.count > 100 }
            page.model?.read(200..<400)
            await wait("the row has come") {
                page.table.rows.loaded.contains { $0.id == late.id }
            }
            #expect(page.selectedRows.map(\.id) == chosen)
            page.model?.tryAgain()
            await wait("the list") { page.table.rows.loaded.count > 100 }
        }
        _ = window
    }

    @Test func theQuestionBeforeDeletingNamesTheRow() async throws {
        let (page, window) = await open(TransactionFilters(account: try account("Joint Checking")))
        let item = try select(page, window) { page.editing.canPerform(.delete, on: $0) }
        page.perform(.delete)
        await wait("the question") { window.attachedSheet != nil }
        let sheet = try #require(window.attachedSheet)
        let words = views(NSTextField.self, in: sheet.contentView).map(\.stringValue)
            .joined(separator: " ")
        for part in [item.words.name, item.words.amount, item.context.day(item.row.date)] {
            #expect(words.contains(part), "\(part) in \(words)")
        }
        window.endSheet(sheet, returnCode: .cancel)
    }

    // MARK: A row of any account

    @Test func aRowIsEditedWhereItStands() async throws {
        let (page, window) = await open(TransactionFilters(account: try account("Joint Checking")))
        let row = try select(page, window) { $0.row.payee == "Wingtip Hardware" }
        #expect(page.canPerform(.editTransaction) && page.canPerform(.voidTransaction) == false)
        page.perform(.editTransaction)
        window.layoutIfNeeded()
        #expect(page.table.isEditing && !page.canPerform(.newTransaction))
        #expect(field("Account", in: window) == nil, "a row stays on its account")
        try type("-39.40", in: field("Amount", in: window), window)
        try type("Paint", in: field("Memo", in: window), window)
        page.table.saveEdit()
        await wait("the row is saved") {
            page.table.rows.loaded.first { $0.id == row.id }?.row.memo == "Paint"
                && !page.table.isEditing
        }
    }

    @Test func eachRowsChangeNamesItsOwnAccount() async throws {
        let sent = refuse("/transactions/{id}")
        let (page, window) = await open()
        var accounts: Set<String> = []
        for path in ["assets.savings", "liabilities.card"] {
            let item = try select(page, window) {
                $0.row.accountPath == path && $0.row.status == "posted" && !$0.row.isTransfer
                    && $0.row.categoryPath != "expenses.taxes"
            }
            page.perform(.category)
            window.layoutIfNeeded()
            let category = try #require(
                field("Category or account", in: window) as? CategoryField, "\(item.row)")
            category.value = "expenses.taxes"
            category.onChange?(category.value)
            page.table.saveEdit()
            await wait("the save ended") { page.table.session?.isSaving == false }
            page.table.cancelEdit()
            accounts.insert(sent.all.last?["account"]?.stringValue ?? "")
        }
        #expect(accounts == ["assets.savings", "liabilities.card"])
    }

    @Test func recommendationsAreChipsHereToo() async throws {
        let (page, window) = await open(TransactionFilters(account: try account("Joint Checking")))
        await wait("a recommendation") {
            page.table.rows.loaded.contains { page.editing.chip(for: $0) != nil }
        }
        let item = try select(page, window) { page.editing.chip(for: $0) != nil }
        #expect(page.canPerform(.confirmMatch) && page.canPerform(.notThisOne))
        #expect(page.editing.preview(of: item) != nil)
        #expect(!views(RecommendationChip.self, in: window.contentView).isEmpty)
    }

    // MARK: A selection link

    @Test func aSelectionsRowsAreEditedAndNoneIsAdded() async throws {
        let (all, _) = await open()
        let hand = try #require(
            all.table.rows.loaded.first { $0.row.status == "posted" && !$0.row.isTransfer })
        let page = SelectionPage(
            route: .selection(TransactionSelection(ids: [hand.id])),
            context: PageContext(session: session, navigator: navigator))
        let window = show(page)
        await wait("its row") { page.table.rows.loaded.count == 1 }
        #expect(!page.canPerform(.newTransaction))
        _ = try select(page, window) { _ in true }
        #expect(page.canPerform(.editTransaction) && !page.canPerform(.duplicate))
        page.perform(.editTransaction)
        window.layoutIfNeeded()
        #expect(page.table.isEditing && field("Payee", in: window) != nil)
        page.table.cancelEdit()
    }

    @Test func aDuplicateIsOnTheAccountOfItsOriginal() async throws {
        let (page, window) = await open()
        let item = try select(page, window) {
            $0.row.accountPath == "liabilities.card" && $0.row.status == "posted"
                && !$0.row.isTransfer
        }
        #expect(page.canPerform(.duplicate))
        page.perform(.duplicate)
        window.layoutIfNeeded()
        #expect(
            (field("Account", in: window) as? CategoryField)?.value == (try account("Example Card"))
        )
        #expect(field("Payee", in: window)?.stringValue == item.row.payee ?? "")
        page.table.cancelEdit()
    }
}
