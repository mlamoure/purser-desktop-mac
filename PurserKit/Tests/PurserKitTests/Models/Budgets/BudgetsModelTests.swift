import Foundation
import Testing

@testable import PurserKit

/// The page's reads and changes, without a window.
@MainActor @Suite struct BudgetsModelTests {
    private final class Server: PurserBackend {
        let requests = FakeBackend()

        init() {
            let synthetic = SyntheticBackend(rows: 10)
            requests.answer { [weak requests] request in
                guard request.method == "GET" else {
                    return APIAnswer(
                        status: 200, body: Data(#"{"id":"\#(BudgetsModelTests.ahead)"}"#.utf8))
                }
                let answer = try await synthetic.send(request)
                guard request.path.hasSuffix("/status"),
                    requests?.requests.contains(where: { $0.method == "PUT" }) == true
                else { return answer }
                // Groceries were $300.00.
                let body = String(decoding: answer.body, as: UTF8.self)
                return APIAnswer(
                    status: 200,
                    body: Data(body.replacing(#""300.00""#, with: #""321.00""#).utf8))
            }
        }

        func send(_ request: APIRequest) async throws -> APIAnswer {
            try await requests.send(request)
        }

        var writes: [APIRequest] { requests.requests.filter { $0.method != "GET" } }
    }

    private nonisolated static let active = "e7bc8ca7-a1a9-470b-bc9a-6cc482d8d760"
    private nonisolated static let ahead = "00000000-0000-4000-8000-00000000b002"
    private nonisolated static let old = "00000000-0000-4000-8000-00000000b003"

    private let server = Server()

    private func model(_ link: BudgetLink = BudgetLink()) async -> BudgetsModel {
        let model = BudgetsModel(
            client: PurserClient(server), reads: Reads(backend: server, socket: nil),
            values: BudgetsSamples.values, today: LedgerDay("2026-12-26"), link: link)
        await read(model)
        return model
    }

    private func read(_ model: BudgetsModel) async {
        await eventually("the budget") { model.isCurrent && !model.categories.isEmpty }
    }

    private func row(_ name: String, _ model: BudgetsModel) throws -> BudgetRow {
        try #require(model.lines.first { $0.name == name })
    }

    @Test func thePageOpensOnTheActiveBudgetAndThisMonth() async throws {
        let model = await model()
        #expect(model.budget?.id == Self.active)
        #expect(model.view?.period == "2026-12")
        #expect(model.rows.map(\.name) == ["Spending", "Income", "Yearly lines"])
        #expect(model.rows[0].children?.last?.name == "Total spending")
        #expect(model.rows[0].children?.contains { $0.name == "Not in this budget" } == true)
        // Every category reads as its name.
        #expect(!model.lines.contains { $0.name.contains(".") })
        #expect(Set(model.lines.map(\.id)).count == model.lines.count)
        #expect(model.listed.count == 2)
        #expect(model.hasArchived)
        #expect(model.lines.contains { $0.period == "Monthly · seasonal" })
    }

    @Test func aYearHasEveryLineInItsSection() async throws {
        let model = await model()
        model.show(.year)
        #expect(!model.isCurrent, "the month's figures are not the year's")
        await read(model)
        #expect(model.rows.map(\.name) == ["Spending", "Income"])
        #expect(model.lines.allSatisfy { $0.yearToDate == nil })
    }

    @Test func aLinkOpensAnArchivedBudget() async throws {
        let model = await model(BudgetLink(budget: Self.old, period: .init("2026")))
        #expect(model.budget?.id == Self.old)
        #expect(model.showsArchived)
        #expect(model.view?.period == "2026")
        #expect(model.lines.allSatisfy { model.editable($0) == nil }, "archived: read only")
        model.showArchived(false)
        #expect(model.budget?.id == Self.active)
    }

    @Test func aBudgetThatHasNotStarted() async throws {
        let model = await model()
        model.choose(Self.ahead)
        await read(model)
        #expect(model.lines.isEmpty)
        model.show(month: LedgerDay("2027-01-01"))
        await read(model)
        #expect(model.status?.warnings.count == 1)
        #expect(!model.lines.isEmpty)
    }

    @Test func anAmountIsWrittenAsTheEditSays() async throws {
        let model = await model()
        let groceries = try row("Groceries", model)
        let target = try #require(model.target(groceries))
        #expect(model.editable(groceries)?.amount == groceries.budget)
        let edit = BudgetEdit(target, amount: Money("321.00")!, in: try #require(model.view))
        try await model.save(edit.entries, in: Self.active)
        let write = try #require(server.writes.first)
        #expect("\(write.method) \(write.path)" == "PUT /budgets/\(Self.active)/lines")
        #expect(write.sent["lines"]?.elements.first?["amount"] == "321.00")
        // The next amount can be opened at once, so the new figures are here already.
        #expect(try row("Groceries", model).budget == Money("321.00"))
        // Totals and the rest of a line are no one's to change.
        let total = try #require(model.rows[0].children?.last)
        #expect(model.editable(total) == nil)
    }

    @Test func aBudgetIsChangedInOneCall() async throws {
        let model = await model()
        try await model.change(Self.active, .activate)
        try await model.change(Self.active, .archive)
        try await model.change(Self.old, .restore(name: "Older plan"))
        try await model.change(Self.old, .restore(name: nil))
        try await model.change(Self.old, .rename("Plan"))
        try await model.delete(Self.old)
        #expect(
            server.writes.map(\.sent) == [
                ["active": true], ["archived": true], ["archived": false, "name": "Older plan"],
                ["archived": false], ["name": "Plan"], .null,
            ])
        #expect(server.writes.last?.method == "DELETE")
    }

    @Test func aNewBudgetIsShown() async throws {
        let model = await model()
        var form = NewBudgetForm(budgets: model.budgets ?? [], today: LedgerDay("2026-12-26")!)
        form.name = "Another"
        form.start = .blank
        try await model.create(form)
        await eventually("the new budget") { model.budget?.id == Self.ahead }
    }
}
