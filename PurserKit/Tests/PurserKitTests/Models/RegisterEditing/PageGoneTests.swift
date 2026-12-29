import Foundation
import Synchronization
import Testing

@testable import PurserKit

/// A window can close while a change of its page is on its way. The change goes on to its end, and
/// what would have followed on the page does not happen.
@MainActor @Suite(.serialized) struct PageGoneTests {
    /// Every write, each held back until it is let go.
    private final class Held: Sendable {
        private let all = Mutex<[APIRequest]>([])
        private let gate = DispatchSemaphore(value: 0)
        var requests: [APIRequest] { all.withLock { $0 } }

        func take(_ request: APIRequest) {
            all.withLock { $0.append(request) }
            gate.wait()
        }
        func letGo() { gate.signal() }
    }

    private let backend = SyntheticBackend(rows: 60)
    private let held = Held()
    private let session: AppSession

    init() async throws {
        session = AppSession(household: backend)
        session.start()
        let session = session
        await eventually("the session") {
            session.today != nil && session.person != nil && !session.accounts.isEmpty
        }
        for path in ["/transactions/{id}", "/transactions/{id}/restore"] {
            backend.answer(path) { [held] request in
                if request.method != "GET" { held.take(request) }
                return try .synthetic(["id": "t1", "date": "2026-12-10", "status": "pending"])
            }
        }
    }

    private func accountPage() async throws -> AccountPageModel {
        let id = try #require(session.accounts.first { $0.name == "Savings" }?.id)
        let page = try #require(AccountPageModel(account: id, session: session))
        page.start()
        await eventually("the page") { page.context != nil && page.today != nil }
        return page
    }

    private func transactions() async throws -> TransactionsModel {
        let page = try #require(TransactionsModel(session: session))
        page.start()
        await eventually("the list") { page.total != nil && page.accounts.isReady }
        return page
    }

    private func row(_ more: [String: JSONValue] = [:]) throws -> RegisterTransaction {
        try sampleRow(
            [
                "status": "pending", "origin": "human", "waiting_for_bank": true,
                "account_path": "assets.savings",
            ].merging(more) { $1 })
    }

    @Test func aChangeOutlivesAnAccountsPage() async throws {
        var page: AccountPageModel? = try await accountPage()
        weak let gone = page
        let editor = try #require(page?.editor)
        let row = try row(["void": ["amount": "-4.5000"]])
        let change = Task { try await editor.restore(row) }
        await eventually("it is sent") { held.requests.count == 1 }
        page = nil
        await eventually("the page is released") { gone == nil }
        held.letGo()
        try await change.value
    }

    @Test func aChangeOutlivesTheTransactionsPage() async throws {
        var page: TransactionsModel? = try await transactions()
        weak let gone = page
        let row = try row(["void": ["amount": "-4.5000"]])
        let editor = try #require(page?.editors.editor(of: row))
        let change = Task { try await editor.restore(row) }
        await eventually("it is sent") { held.requests.count == 1 }
        page = nil
        await eventually("the page is released") { gone == nil }
        held.letGo()
        try await change.value
    }

    /// The rows to choose from may come when the sheet that asked for them has gone.
    @Test func aPickersAnswerOutlivesItsPage() async throws {
        let row = try row()
        backend.answer("/transactions") { [held] request in
            held.take(request)
            return try .synthetic([
                "items": [["id": "b1", "date": "2026-12-10", "status": "posted"]], "total": 1,
            ])
        }
        var page = TransactionsModel(session: session)
        page?.accounts.start()
        await eventually("the accounts") { page?.accounts.isReady == true }
        weak let gone = page
        let picker = try #require(page?.editors.editor(of: row)).paymentPicker(row)
        let reading = Task { await picker.read() }
        await eventually("it is asked") { held.requests.count == 1 }
        page = nil
        await eventually("the page is released") { gone == nil }
        held.letGo()
        await reading.value
    }

    /// The fields and the category of a row go out one after the other.
    @Test func theSecondPartOfAnEditStillNamesItsAccount() async throws {
        var page: AccountPageModel? = try await accountPage()
        weak let gone = page
        let editing = RowEditing(try row(), editor: try #require(page?.editor))
        editing.fields.payee = "Fourth Coffee"
        editing.fields.category = "expenses.taxes"
        let save = Task { _ = try await editing.save() }
        await eventually("the first part is sent") { held.requests.count == 1 }
        page = nil
        await eventually("the page is released") { gone == nil }
        held.letGo()
        await eventually("the second part is sent") { held.requests.count == 2 }
        held.letGo()
        try await save.value
        #expect(held.requests.last?.sent["account"] == "assets.savings")
        #expect(held.requests.last?.sent["category"] == "expenses.taxes")
    }
}
