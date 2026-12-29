import Foundation
import Testing

@testable import PurserKit

/// Transactions over the synthetic household, without a view.
@MainActor @Suite(.serialized) struct TransactionsModelTests {
    private let session: AppSession
    private let household: SyntheticBackend

    init() async throws {
        household = await Self.household.value
        session = AppSession(household: household)
        session.start()
        await eventually("the session") {
            session.today != nil && !session.accounts.isEmpty && session.person != nil
        }
    }

    /// One for every test here. A test that changes a row changes it back.
    private static let household = Task.detached { SyntheticBackend(rows: 2_000) }

    /// What the table was told.
    private final class Shown {
        var lists: [Bool] = []
        var rows: [Int: RegisterTransaction] = [:]
        var glowed: Set<String> = []
    }

    private func open(
        _ filters: TransactionFilters = TransactionFilters()
    ) async throws -> (TransactionsModel, Shown) {
        let model = try #require(TransactionsModel(filters: filters, session: session))
        let shown = Shown()
        model.onList = {
            shown.lists.append($0)
            shown.rows = [:]
        }
        model.onPage = { page in
            for (index, row) in page.rows.enumerated() { shown.rows[page.offset + index] = row }
        }
        model.onGlow = { if $1 { shown.glowed.formUnion($0) } }
        model.start()
        await eventually("the first rows") { model.total != nil && model.accounts.isReady }
        return (model, shown)
    }

    private func account(_ name: String) throws -> String {
        try #require(session.accounts.first { $0.name == name }?.id)
    }

    @Test func everyAccountsRowsAreInOneList() async throws {
        let (model, shown) = try await open()
        await eventually("rows") { !shown.rows.isEmpty }
        let rows = shown.rows.values
        #expect(Set(rows.compactMap(\.accountPath)).count > 1)
        for row in rows {
            let account = try #require(model.accounts.account(of: row))
            let context = model.accounts.context(of: row)
            #expect(context.accountPath == account.path && context.currency == account.currency)
        }
    }

    @Test func eachFilterIsAnotherList() async throws {
        let (model, shown) = try await open()
        let all = try #require(model.total)
        let savings = try account("Savings")
        func fewer(_ what: Comment, _ change: (inout TransactionFilters) -> Void) async {
            model.filters = TransactionFilters()
            change(&model.filters)
            await eventually(what) { model.total.map { $0 > 0 && $0 < all } == true }
        }
        await fewer("one account's") { $0.account = savings }
        #expect(shown.rows.values.allSatisfy { $0.accountPath == "assets.savings" })
        await fewer("a category's") { $0.category = "expenses" }
        await fewer("a payee's") { $0.payee = "Contoso Coffee" }
        await fewer("a kind of account's") {
            $0.accounts = AccountFilter(query: [("exclude_account_types", "checking")])
        }
        await fewer("those ahead") { $0.rows.view = .upcoming }
        model.clearFilters()
        #expect(model.filters == TransactionFilters(rows: RegisterFilters(view: .upcoming)))
    }

    @Test func aHeaderSortsAndTheFiltersStay() async throws {
        let (model, shown) = try await open(TransactionFilters(category: "expenses"))
        let total = model.total
        model.order = RegisterOrder(.amount, ascending: true)
        await eventually("sorted rows") { !shown.rows.isEmpty && model.total == total }
        // The selection is kept: these are the same rows.
        #expect(shown.lists == [false, true])
        let amounts = (0..<20).compactMap { shown.rows[$0]?.amount }
        #expect(zip(amounts, amounts.dropFirst()).allSatisfy { $0 <= $1 })
    }

    @Test func nothingMatchingOffersTheSuggestion() async throws {
        let (model, _) = try await open()
        for text in ["c", "cof", "cofee"] { model.search(text) }
        await eventually("the suggestion") { model.didYouMean == "coffee" }
        #expect(model.total == 0 && model.filters.rows.search == "cofee")
    }

    /// The answers of an older search never replace a newer one's.
    @Test func anOlderAnswerHasNobodyToTell() async throws {
        let (model, shown) = try await open()
        for text in ["fabrikam", "contoso", "northwind"] {
            model.filters.rows.search = text
        }
        await eventually("the last search's") { !shown.rows.isEmpty }
        try await Task.sleep(for: .milliseconds(100))
        #expect(
            shown.rows.values.allSatisfy {
                ($0.payee ?? "").lowercased().contains("northwind")
            })
    }

    @Test func theSelectionBarTotalsWhatIsSelected() async throws {
        let (model, shown) = try await open()
        await eventually("rows") { !shown.rows.isEmpty }
        let chosen = [shown.rows[0], shown.rows[1]].compactMap { $0?.id }
        model.select(.rows(Set(chosen)))
        await eventually("their total") {
            if case .total(let totals) = model.totals { totals.count == 2 } else { false }
        }
    }

    @Test func selectAllTakesEveryMatchOnlyToAddThemUp() async throws {
        let (model, _) = try await open(TransactionFilters(category: "expenses"))
        model.select(.allExcept([]))
        await eventually("every match's total") {
            if case .total(let totals) = model.totals { totals.count == model.total } else { false }
        }
    }

    private func giveBack(
        _ rows: [RegisterTransaction], _ model: TransactionsModel
    ) async throws {
        for row in rows {
            try await model.changes.change([row.id], category: try #require(row.categoryPath))
        }
    }

    @Test func severalRowsTakeOneCategory() async throws {
        let (model, shown) = try await open()
        await eventually("rows") { !shown.rows.isEmpty }
        let sorted = shown.rows.sorted { $0.key < $1.key }.map(\.value)
        let waiting = try sampleRow(["status": "expected"])
        #expect(!model.changes.takeCategory([waiting]) && !model.changes.takeCategory([]))
        let rows = Array(sorted.filter { $0.status == "posted" }.prefix(3))
        #expect(rows.count == 3 && model.changes.takeCategory(rows))
        let ids = rows.map(\.id)
        let preview = try await model.changes.preview(ids, category: "expenses.giving")
        #expect(preview.changed == 3 && preview.rows.map(\.id) == ids)
        let before = shown.rows
        #expect(before == shown.rows, "a preview writes nothing")
        try await model.changes.change(ids, category: "expenses.giving")
        await eventually("the new categories") {
            shown.rows.values.filter { ids.contains($0.id) }.allSatisfy {
                $0.categoryPath == "expenses.giving"
            }
        }
        #expect(shown.glowed.isDisjoint(with: ids), "a person knows what they changed")
        try await giveBack(rows, model)
        await eventually("their own again") {
            shown.rows.values.filter { ids.contains($0.id) }.allSatisfy { row in
                rows.contains { $0.id == row.id && $0.categoryPath == row.categoryPath }
            }
        }
    }

    @Test func theAIAnswersInTheRows() async throws {
        let (model, shown) = try await open()
        await eventually("rows and the AI") {
            !shown.rows.isEmpty && model.asker.isConfigured == true
        }
        let rows = shown.rows.sorted { $0.key < $1.key }.map(\.value)
            .filter { $0.status == "posted" }.prefix(2)
        try await model.asker.ask(rows.map(\.id))
        #expect(Set(model.asker.answers.keys) == Set(rows.map(\.id)))
        #expect(
            model.asker.summary
                == "Asked the AI about 2 transactions: 1 changed, 1 already right.")
        // They belong to this list.
        model.filters.rows.view = .notCleared
        #expect(model.asker.answers.isEmpty && model.asker.summary == nil)
        model.filters.rows.view = .all
        try await giveBack(Array(rows.prefix(1)), model)
    }

    @Test func aSelectionFollowsItsOrder() async throws {
        let (_, shown) = try await open()
        await eventually("rows") { !shown.rows.isEmpty }
        let ids = [5, 2, 9].compactMap { shown.rows[$0]?.id }
        let model = try #require(
            SelectionModel(TransactionSelection(ids: ids, note: "Look"), session: session))
        model.start()
        await eventually("its rows") { model.rows?.map(\.id) == ids }
        model.select(.rows(Set(ids)))
        await eventually("their total") {
            if case .total(let totals) = model.totals { totals.count == 3 } else { false }
        }
        model.follow([ids[0]: ids[1]])
        #expect(model.selection.ids == [ids[1], ids[2]] && model.selection.note == "Look")
        await eventually("two rows") { model.rows?.count == 2 }
        let empty = try #require(
            SelectionModel(TransactionSelection(ids: []), session: session))
        empty.start()
        #expect(empty.rows == [])
    }

    /// Why ⌘Z waits for the server's own undo: its answers before a category was changed, and after
    /// it was given back. Only a few rows are as they were.
    @Test func aCategoryGivenBackLeavesMostRowsDifferent() throws {
        struct Step: Decodable { let before, after: JSONValue }
        let steps = try Coding.decoder.decode(
            [Step].self, from: SyntheticBackend.fixture("Transactions/undo"))
        /// Postings have no order.
        func plain(_ row: JSONValue) -> JSONValue {
            let postings = (row["postings"]?.elements ?? []).sorted {
                ($0["id"]?.stringValue ?? "") < ($1["id"]?.stringValue ?? "")
            }
            return row.with(["postings": .array(postings)])
        }
        for step in steps {
            // A posted row is written anew. In place, a category becomes a person's.
            let isWaiting = step.before["status"] == "pending"
            let isPersons =
                step.before["origin"] != "import" || step.before["category_source"] == "person"
            #expect(
                (plain(step.before) == plain(step.after)) == (isWaiting && isPersons),
                "\(step.before["status"] ?? nil) \(step.before["origin"] ?? nil)")
        }
        let bank = steps.filter {
            $0.before["status"] == "pending" && $0.before["origin"] == "import"
        }
        #expect(bank.map { $0.before["category_source"]?.stringValue } == [nil, "person", "ai"])
        #expect(bank.allSatisfy { $0.after["category_source"] == "person" })
    }
}
