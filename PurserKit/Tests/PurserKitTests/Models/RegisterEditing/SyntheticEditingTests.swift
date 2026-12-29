import Foundation
import Testing

@testable import PurserKit

/// The editor against what the server answered: `record_editing.py` sent the server these bodies,
/// and the synthetic household refuses any other.
@MainActor @Suite(.serialized) struct SyntheticEditingTests {
    private struct Problem: Error { let description: String }

    private let household = SyntheticBackend(rows: 60)
    private let session: AppSession
    private let page: AccountPageModel
    private let id: String

    init() async throws {
        session = AppSession(household: household)
        session.start()
        let session = session
        await eventually("the session") { session.today != nil && !session.accounts.isEmpty }
        id = try #require(session.accounts.first { $0.connection != nil }?.id)
        page = try #require(AccountPageModel(account: id, session: session))
        let page = page
        page.start()
        await eventually("the page") { page.context != nil && page.today != nil }
    }

    private var editor: RegisterEditor { page.editor }

    private func rows() async throws -> [RegisterTransaction] {
        let client = PurserClient(household)
        return try await client.get(
            .get(
                "/transactions",
                query: RegisterFilters(showsVoided: true).query(account: id, today: nil)
                    + [("status", "upcoming"), ("limit", "200")]), as: RegisterPage.self
        ).items
    }

    private func row(_ name: String, _ status: String? = nil) async throws -> RegisterTransaction {
        try #require(
            try await rows().first {
                ($0.payee ?? $0.description ?? "").contains(name)
                    && (status == nil || $0.status == status)
            }, "\(name)")
    }

    private func money(_ text: String) -> Money? { Money(text) }

    @Test func rowsAreAdded() async throws {
        let today = try #require(page.today)
        let added = try await editor.add(
            RowFields(
                date: today, payee: "Fourth Coffee", category: "expenses.food.coffee",
                amount: money("-4.75")))
        #expect(try await row("Fourth Coffee").id == added)
        _ = try await editor.add(
            RowFields(
                date: today.adding(days: 6), payee: "Wide World Importers",
                category: "expenses.shopping", amount: money("-30.00")))
        #expect(try await row("Wide World Importers").status == "expected")
        _ = try await editor.add(
            RowFields(date: today, category: "[assets.savings]", amount: money("-25.00")))
        #expect(try await rows().contains { $0.isTransfer && $0.amount == money("-25") })
    }

    @Test func onlyWhatChangedIsSent() async throws {
        let editing = RowEditing(try await row("Wingtip Hardware"), editor: editor)
        editing.fields.amount = money("-39.40")
        editing.fields.memo = "Paint"
        guard case .done = try await editing.save() else { throw Problem(description: "asked") }
        let saved = try await row("Wingtip Hardware")
        #expect(saved.amount == money("-39.40") && saved.memo == "Paint")
    }

    @Test func aPostedRowIsReviewed() async throws {
        let coffee = try await row("Contoso Coffee")
        let editing = RowEditing(coffee, editor: editor)
        editing.fields.amount = money("-7.45")
        guard case .review(let review) = try await editing.save() else {
            throw Problem(description: "saved without a review")
        }
        #expect(!review.changes.isEmpty && review.removals.isEmpty)
        #expect(try await row("Contoso Coffee").amount == coffee.amount, "nothing is saved yet")
        try await editor.apply(review)
        #expect(try await row("Contoso Coffee").amount == money("-7.45"))
    }

    @Test func aSplitIsMadeAndRemoved() async throws {
        let grocer = try await row("Northwind Grocers")
        var draft = try await editor.split(grocer)
        draft.add()
        for (line, (category, amount)) in zip(
            draft.lines,
            [
                ("expenses.food.groceries", "-50.00"), ("expenses.shopping", "-20.00"),
                ("expenses.food.coffee", "-14.12"),
            ])
        {
            draft.setCategory(category, of: line.id)
            draft.setAmount(money(amount), of: line.id)
        }
        #expect(draft.problem == nil)
        _ = try await editor.save(draft, of: grocer)
        let split = try await row("Northwind Grocers")
        #expect(split.splitLines == 3)
        #expect(
            try await editor.split(split).lines.map(\.category).first == "expenses.food.groceries")
        try await editor.removeSplit(split)
        #expect(try await row("Northwind Grocers").splitLines == 0)
    }

    @Test func recommendationsAreAnswered() async throws {
        let editor = editor
        let (paid, other) = (try await row("CDR 0042"), try await row("TRB 0043"))
        await eventually("the matches") {
            !editor.recommendations(paid).isEmpty && !editor.recommendations(other).isEmpty
        }
        guard case .match(let match)? = editor.recommendations(paid).first,
            case .match(let wrong)? = editor.recommendations(other).first,
            case .split(let split)? = editor.recommendations(
                try await row("Example Warehouse")
            ).first,
            case .transfer(let pair)? = editor.recommendations(
                try await row("Example Online Debit")
            ).first
        else { throw Problem(description: "a recommendation is missing") }
        _ = try await editor.confirm(match)
        try await editor.reject(wrong)
        #expect(editor.recommendations(other).isEmpty)
        try await editor.decide(split, .accept, of: try await row("Example Warehouse"))
        #expect(try await row("Example Warehouse").splitLines == 2)
        let link = editor.linkModel(pair)
        await link.read()
        try await editor.link(pair, link.options)
        #expect(try await rows().contains { $0.isTransfer && $0.amount == money("-250") })
    }

    @Test func rowsAreVoidedRestoredAndDeleted() async throws {
        try await editor.void(try await row("Fabrikam Fuel"), note: "Listed twice")
        let voided = try await row("Fabrikam Fuel")
        #expect(voided.void != nil && editor.offers(voided).restore)
        try await editor.restore(voided)
        #expect(try await row("Fabrikam Fuel").void == nil)
        try await editor.delete(try await row("Coho Vineyard"))
        #expect(try await rows().contains { $0.payee == "Coho Vineyard" } == false)
    }

    @Test func occurrencesAreEnteredChangedAndSkipped() async throws {
        let lessons = try await rows().filter {
            $0.payee == "Birch Music School" && $0.status == "expected"
        }.sorted { $0.date < $1.date }
        let (next, later) = (try #require(lessons.first), try #require(lessons.last))
        try await editor.override(later, amount: money("-90.00"), date: later.date)
        #expect(try await rows().first { $0.id == later.id }?.amount == money("-90"))
        try await editor.skip(later)
        #expect(try await rows().contains { $0.id == later.id } == false)
        #expect(try await editor.enter(next) == nil)
        #expect(try await rows().first { $0.id == next.id }?.status == "pending")
    }

    @Test func aRefusalSaysWhatTheServerSaid() async throws {
        let hardware = try await row("Wingtip Hardware")
        do {
            _ = try await editor.setCategory(hardware, "expenses.gone")
            throw Problem(description: "not refused")
        } catch let error as PurserError {
            #expect(ErrorWords(error).sentence.contains("not found"))
        }
    }

    /// `prove_undo.py` made each change, then the one call that could take it back, and compared
    /// the row and its history. None is exact, so ⌘Z waits for the server's own undo.
    @Test func noChangeIsTakenBackExactly() throws {
        struct Kind: Decodable {
            let kind: String
            let refused: String?
            let row: [String]
            let history: Bool
            var isExact: Bool { refused == nil && row.isEmpty && !history }
        }
        let kinds = try Coding.decoder.decode(
            [Kind].self, from: SyntheticBackend.fixture("AccountEditing/undo"))
        #expect(kinds.count == 27)
        #expect(kinds.filter(\.isExact).map(\.kind) == [])
    }
}
