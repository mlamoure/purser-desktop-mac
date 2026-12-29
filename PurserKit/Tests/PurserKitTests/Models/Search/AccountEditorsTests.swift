import Foundation
import Synchronization
import Testing

@testable import PurserKit

/// Changing rows in a list across accounts: each goes out for the account it is listed under.
@MainActor @Suite(.serialized) struct AccountEditorsTests {
    private final class Writes: Sendable {
        private let all = Mutex<[APIRequest]>([])
        func add(_ request: APIRequest) { all.withLock { $0.append(request) } }
        var calls: [String] { all.withLock { $0 }.map { "\($0.method) \($0.path)" } }
        var last: JSONValue { all.withLock { $0.last }?.sent ?? .null }
    }

    private let backend = SyntheticBackend(rows: 60)
    private let writes = Writes()
    private let session: AppSession
    private let model: TransactionsModel
    private var editors: AccountEditors { model.editors }

    init() async throws {
        session = AppSession(household: backend)
        session.start()
        let session = session
        await eventually("the session") { session.today != nil && session.person != nil }
        model = try #require(
            TransactionsModel(
                filters: TransactionFilters(), session: session, patience: .milliseconds(300)))
        let model = model
        model.start()
        await eventually("the list") { model.total != nil && model.accounts.isReady }
    }

    private func id(_ path: String) throws -> String {
        try #require(model.accounts.accounts.first { $0.path == path }?.id)
    }

    /// Answers a write, and notes it. A read of the path goes where it went.
    private func answer(
        _ path: String, _ answer: @escaping @Sendable () throws -> JSONValue = { [:] }
    ) {
        let before = backend.handler(of: path)
        backend.answer(path) { [writes] request in
            if request.method == "GET" {
                guard let before else { throw SyntheticRefusal.unanswered(request) }
                return try before(request)
            }
            writes.add(request)
            return APIAnswer(status: 200, body: try Coding.encoder.encode(try answer()))
        }
    }

    private func fields(_ category: String, _ amount: String) throws -> RowFields {
        RowFields(
            date: try #require(session.today), payee: "Fourth Coffee", category: category,
            amount: Money(amount))
    }

    @Test func eachRowHasTheEditorOfItsAccount() throws {
        let card = try sampleRow(["account_path": "liabilities.card"])
        let editor = try #require(editors.editor(of: card))
        #expect(editor.account == (try id("liabilities.card")))
        #expect(editors.editor(of: card) === editor, "there is one for each account")
        #expect(
            editors.editor(of: try sampleRow(["account_path": "assets.savings"])) !== editor)
        #expect(editors.editor(of: try sampleRow(["account_path": "assets.unknown"])) == nil)
        #expect(editors.editor(of: try sampleRow(["account_path": nil])) == nil)
        #expect(
            editor.categories(moneyIn: false).choices.contains { $0.value == "[assets.savings]" })
        #expect(
            !editor.categories(moneyIn: false).choices.contains { $0.value == "[liabilities.card]" }
        )
    }

    /// The list signs a transfer for the account that pays, and the server takes the amount as that
    /// account's side.
    @Test func aTransfersNewAmountIsThePayingAccounts() async throws {
        backend.answer("/transactions/{id}") { [writes] request in
            if request.method != "GET" { writes.add(request) }
            return try .synthetic(["id": "t1", "date": "2026-12-10", "status": "pending"])
        }
        let sent = try sampleRow([
            "status": "pending", "origin": "human", "is_transfer": true, "amount": "25.0000",
            "account_path": "assets.savings", "transfer_account_path": "assets.checking",
            "category_path": nil, "transfer_editable": true,
        ])
        let row = model.filters.shown(sent)
        #expect(row.amount == Money("-25.0000"))
        let editing = RowEditing(row, editor: try #require(editors.editor(of: row)))
        #expect(editing.editsFields)
        editing.fields.amount = Money("-30.00")
        _ = try await editing.save()
        #expect(writes.calls == ["PATCH /transactions/t1"])
        #expect(writes.last == ["amount": "-30.00", "account": "assets.savings"])
    }

    @Test func aRowIsReadOnItsAccountBeforeItIsChanged() async throws {
        let asked = Mutex<[String?]>([])
        backend.answer("/transactions/{id}") { [writes] request in
            if request.method == "GET" {
                asked.withLock { $0.append(request.query.first { $0.name == "account" }?.value) }
                // The bank's row took its place.
                return try .synthetic(["id": "b1", "date": "2026-12-10", "status": "posted"])
            }
            writes.add(request)
            return try .synthetic([:])
        }
        let row = try sampleRow([
            "status": "pending", "origin": "human", "waiting_for_bank": true,
            "account_path": "assets.savings",
        ])
        let editor = try #require(editors.editor(of: row))
        await #expect(throws: StaleEdit.self) { try await editor.delete(row) }
        #expect(asked.withLock { $0 } == [try id("assets.savings")])
        #expect(writes.calls.isEmpty)
    }

    // MARK: A new row

    @Test func nothingIsSentBeforeAnAccountIsChosen() async throws {
        answer("/transactions")
        #expect(editors.canAdd)
        let new = NewRowEditing(try fields("expenses.food.coffee", "-4.75"), editor: nil)
        #expect(new.hint == "Choose the account the transaction belongs to.")
        await #expect(throws: RowProblem.account) { _ = try await new.save() }
        await #expect(throws: RowProblem.account) { _ = try await new.saveAgain() }
        #expect(writes.calls.isEmpty)
    }

    @Test func aNewRowGoesToTheChosenAccount() async throws {
        answer("/transactions") {
            ["id": "n1", "date": "2026-12-26", "status": "pending"]
        }
        let new = NewRowEditing(try fields("expenses.food.coffee", "-4.75"), editor: nil)
        new.editor = editors.editor(forNewOn: try id("assets.savings"))
        #expect(new.hint == "The manual transaction counts from its date.")
        new.editor = editors.editor(forNewOn: try id("assets.joint_checking"))
        #expect(new.hint?.contains("When the bank’s transaction matches") == true)
        guard case .done(let added) = try await new.save() else {
            Issue.record("not saved")
            return
        }
        let joint = try id("assets.joint_checking")
        #expect(added.id == "n1" && added.account == joint)
        #expect(added.date == new.fields.date)
        #expect(writes.calls == ["POST /transactions"])
        #expect(writes.last["account"] == "assets.joint_checking")
        #expect(new.account == (try id("assets.joint_checking")))
    }

    @Test func aTransferToItsOwnAccountIsNotSent() async throws {
        answer("/transactions/transfer")
        let new = NewRowEditing(
            try fields("[assets.savings]", "-25.00"),
            editor: editors.editor(forNewOn: try id("assets.savings")))
        await #expect(throws: RowProblem.self) { _ = try await new.save() }
        #expect(writes.calls.isEmpty)
    }

    /// The account may be changed after an answer was lost. The question is still about the row that
    /// was sent, on the account it was sent to.
    @Test func aLostAnswerIsAskedAboutOnTheAccountItWasSentTo() async throws {
        let asked = Mutex<[String?]>([])
        backend.answer("/transactions") { [writes] request in
            if request.method == "GET" {
                asked.withLock { $0.append(request.query.first { $0.name == "account" }?.value) }
                return try .synthetic(["items": [], "total": 0])
            }
            writes.add(request)
            throw PurserError.unreachable("timed out")
        }
        let (savings, checking) = (try id("assets.savings"), try id("assets.checking"))
        let new = NewRowEditing(
            try fields("expenses.food.coffee", "-4.75"), editor: editors.editor(forNewOn: savings))
        guard case .doubt = try await new.save() else {
            Issue.record("no doubt")
            return
        }
        new.editor = editors.editor(forNewOn: checking)
        asked.withLock { $0 = [] }
        guard case .doubt = try await new.save() else {
            Issue.record("no doubt")
            return
        }
        #expect(writes.calls.count == 1, "it is not sent again by itself")
        #expect(asked.withLock { $0 }.contains(savings))
        #expect(!asked.withLock { $0 }.contains(checking))
        #expect(new.account == savings)
    }

    @Test func aClosedAccountTakesNoNewRow() async throws {
        let closed = try id("assets.savings")
        let before = try #require(backend.handler(of: "/accounts"))
        backend.answer("/accounts") { request in
            let list = try before(request).decode([JSONValue].self)
            return try .synthetic(
                .array(
                    list.map {
                        $0["id"] == .string(closed)
                            ? $0.with(["closed_at": "2026-12-01T00:00:00Z"]) : $0
                    }))
        }
        let session = AppSession(household: backend)
        session.start()
        await eventually("the session") { session.today != nil && session.person != nil }
        let model = try #require(TransactionsModel(session: session))
        model.start()
        await eventually("the accounts") { model.accounts.isReady }
        #expect(model.editors.editor(forNewOn: closed) == nil)
        #expect(!model.editors.choices.choices.contains { $0.value == closed })
        #expect(model.editors.choices.choices.count > 3)
    }

    // MARK: After it is saved

    @Test func aNewRowIsSelectedOrThePageSaysThatItIsNotShown() async throws {
        var shown: [String] = []
        model.onReveal = { shown.append($0) }
        let first = try #require(model.list?.pagesRead.first?.rows.first)
        let account = try id("assets.savings")
        model.reveal(.init(id: first.id, account: account))
        #expect(shown == [first.id] && model.unseen == nil)
        model.reveal(.init(id: "elsewhere", account: account))
        #expect(model.unseen == nil)
        await eventually("it is said") { model.unseen?.id == "elsewhere" }
        #expect(shown == [first.id])
        // Another list says nothing of it.
        model.filters.account = account
        #expect(model.unseen == nil)
        // The person went on to another row meanwhile: a row that comes is not selected any more,
        // and one that does not is still told of.
        model.reveal(.init(id: "elsewhere", account: account))
        model.keepSelection()
        await eventually("it is said") { model.unseen?.id == "elsewhere" }
        #expect(shown == [first.id])
        model.forgetUnseen()
        // A row that is only looked for says nothing at all.
        model.reveal("elsewhere")
        try await Task.sleep(for: .milliseconds(500))
        #expect(model.unseen == nil)
    }
}
