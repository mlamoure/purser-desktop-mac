import Foundation
import Testing

@testable import PurserKit

/// The account page over the synthetic household, without a view.
@MainActor @Suite(.serialized) struct AccountPageModelTests {
    private let session: AppSession
    private let defaults = MemoryDefaults()

    init() async throws {
        session = AppSession(household: await Self.household.value)
        session.start()
    }

    /// One for every test here, made away from the main actor, which other tests need meanwhile.
    /// A test that changes a row changes it back.
    private static let household = Task.detached { SyntheticBackend(rows: 2_000) }

    /// What the table was told.
    private final class Shown {
        var lists: [Bool] = []
        var pages: [RegisterList.Page] = []
        var revealed: [String] = []
        var glowed: Set<String> = []
        /// The rows by place, as the table would have them.
        var rows: [Int: RegisterTransaction] = [:]
    }

    private func ready() async {
        await eventually("the session") { session.today != nil && !session.accounts.isEmpty }
    }

    private func fed() throws -> String {
        try #require(session.accounts.first { $0.connection != nil }?.id)
    }

    private func open(
        _ id: String, transaction: String? = nil
    ) async throws -> (AccountPageModel, Shown) {
        let model = try #require(
            AccountPageModel(
                account: id, transaction: transaction, session: session, defaults: defaults))
        let shown = Shown()
        model.onList = {
            shown.lists.append($0)
            shown.rows = [:]
        }
        model.onPage = { page in
            shown.pages.append(page)
            for (index, row) in page.rows.enumerated() { shown.rows[page.offset + index] = row }
        }
        model.onReveal = { shown.revealed.append($0) }
        model.onGlow = { if $1 { shown.glowed.formUnion($0) } }
        model.start()
        await eventually("the first rows") { !shown.pages.isEmpty }
        return (model, shown)
    }

    @Test func aPageReadsItsAccountAndRows() async throws {
        await ready()
        let (model, shown) = try await open(try fed())
        #expect(model.account?.hasFeed == true && model.context != nil)
        #expect(model.total == shown.pages.last?.total)
        await eventually("the rows to review") { model.reviewCount == 4 }
        #expect(model.chart?.forecast == 30 && model.chart?.history == "3m")
    }

    @Test func aFilterIsAnotherListAndAnOrderKeepsTheSelection() async throws {
        await ready()
        let (model, shown) = try await open(try fed())
        let all = model.total
        model.filters.view = .notCleared
        await eventually("fewer rows") { model.total == 7 }
        model.filters.view = .all
        await eventually("every row") { model.total == all }
        model.order = RegisterOrder(.amount)
        await eventually("the largest first") {
            shown.rows[0]?.amount.map { !$0.isNegative } == true && model.total == all
        }
        #expect(shown.lists == [false, false, false, true])
        // The same filters again change nothing.
        model.filters.view = .all
        #expect(shown.lists.count == 4)
    }

    @Test func typingAsksOnceItRests() async throws {
        await ready()
        let (model, shown) = try await open(try fed())
        for text in ["c", "co", "cofee"] { model.search(text) }
        await eventually("the suggestion") { model.didYouMean == "coffee" }
        #expect(model.total == 0 && shown.lists.count == 2)
        // Nothing to wait for.
        model.search("")
        #expect(model.filters.search.isEmpty && shown.lists.count == 3)
    }

    @Test func aDayOfTheChartOpensWhereItsRowsAre() async throws {
        await ready()
        let (model, _) = try await open(try fed())
        let today = try #require(session.today)
        let ahead = today.adding(days: 3)
        model.show(ahead)
        #expect(model.filters.view == .upcoming)
        #expect(model.filters.dates == DayRange(start: ahead, end: ahead))
        model.show(today)
        #expect(model.filters.view == .all)
        model.filters.view = .notCleared
        model.show(today)
        #expect(model.filters.view == .notCleared)
        model.showNotCleared()
        #expect(model.filters == RegisterFilters(view: .notCleared))
    }

    @Test func aLinkFindsItsRowDeepInTheRegister() async throws {
        await ready()
        let id = try #require(session.accounts.first { $0.name == "Everyday Checking" }?.id)
        let client = try #require(session.client)
        let page = try await client.get(
            .get(
                "/transactions",
                query: RegisterFilters().query(account: id, today: nil)
                    + [("limit", "200"), ("offset", "1200")]), as: RegisterPage.self)
        let row = try #require(page.items.dropFirst(57).first)
        let (model, shown) = try await open(id, transaction: row.id)
        await eventually("the row's page") { shown.rows[1_257]?.id == row.id }
        #expect(shown.revealed == [row.id] && model.link == nil)
        // The first page and the row's, and nothing between them.
        await eventually("the head") { shown.rows[0] != nil }
        #expect(shown.rows[600] == nil)
    }

    @Test func aLinkToAPlanOpensUpcoming() async throws {
        await ready()
        let id = try fed()
        let client = try #require(session.client)
        let plans = try await client.get(
            .get(
                "/transactions",
                query: RegisterFilters(view: .upcoming).query(account: id, today: nil)
                    + [("limit", "50")]), as: RegisterPage.self)
        let plan = try #require(plans.items.last)
        let (model, shown) = try await open(id, transaction: plan.id)
        await eventually("the plan") { shown.revealed == [plan.id] }
        #expect(model.filters.view == .upcoming)
    }

    @Test func aLinkToAVoidedRowShowsVoidedRows() async throws {
        await ready()
        let id = try fed()
        let client = try #require(session.client)
        let rows = try await client.get(
            .get(
                "/transactions",
                query: RegisterFilters(showsVoided: true).query(account: id, today: nil)
                    + [("limit", "200")]), as: RegisterPage.self)
        let voided = try #require(rows.items.first { $0.void != nil })
        let (model, shown) = try await open(id, transaction: voided.id)
        await eventually("the voided row") { shown.revealed == [voided.id] }
        #expect(model.filters.showsVoided)
    }

    @Test func aRowThatMovedSaysWhere() async throws {
        await ready()
        let (_, there) = try await open(try fed())
        let row = try #require(there.rows[0])
        let other = try #require(session.accounts.first { $0.connection == nil }?.id)
        let (model, _) = try await open(other, transaction: row.id)
        #expect(model.link == .moved(account: try fed(), transaction: row.id))
        let (gone, _) = try await open(other, transaction: "no-such-row")
        #expect(gone.link == .failed("No such transaction."))
    }

    @Test func aMarkShowsAndIsTakenBack() async throws {
        await ready()
        let (model, shown) = try await open(try fed())
        func row(_ id: String) -> RegisterTransaction? { shown.rows.values.first { $0.id == id } }
        let waiting = try #require(
            shown.rows.values.first { $0.clearingStatus == "not_cleared" && $0.status == "posted" })
        #expect(model.marking([waiting]) == true)
        try await model.mark([waiting], cleared: true)
        await eventually("the mark") { row(waiting.id)?.clearingMarked == true }
        // The person knows what they clicked.
        #expect(shown.glowed.isEmpty)
        let marked = try #require(row(waiting.id))
        #expect(model.marking([marked]) == false)
        try await model.mark([marked], cleared: false)
        await eventually("no mark") { row(waiting.id) == waiting }
    }

    /// A change that another window, person or agent made.
    @Test func anAccountRenamedElsewhereSaysItsOldName() async throws {
        await ready()
        let id = try fed()
        let (model, _) = try await open(id)
        let client = try #require(session.client)
        let reads = try #require(session.reads)
        let name = try #require(model.account?.name)
        #expect(model.accountChange == nil)
        func rename(_ name: String) async throws {
            _ = try await client.write(.json("PATCH", "/accounts/\(id)", ["name": .string(name)]))
            reads.refresh("/accounts", "/accounts/\(id)")
        }
        try await rename("Another Name")
        await eventually("the old name") { model.accountChange?.title == "was \(name)" }
        #expect(model.accountChange?.balance == nil)
        try await rename(name)
        await eventually("the name again") { model.account?.name == name }
    }

    @Test func theBanksOwnMarksAreNotAPersons() async throws {
        await ready()
        let (model, shown) = try await open(try fed())
        let bank = try #require(
            shown.rows.values.first { $0.clearingStatus == "cleared" && !$0.clearingMarked })
        let waiting = try #require(shown.rows.values.first { $0.clearingStatus == "not_cleared" })
        #expect(model.marking([bank]) == nil)
        #expect(model.marking([waiting, bank]) == nil)
        #expect(model.marking([]) == nil)
    }

    @Test func aLinkBringsItsFiltersAndForecastAndNeitherIsRemembered() async throws {
        await ready()
        let id = try fed()
        var filters = RegisterFilters()
        filters.needsReview = true
        let model = try #require(
            AccountPageModel(
                account: id, filters: filters, forecast: 90, session: session, defaults: defaults))
        model.start()
        await eventually("the chart") { model.chart != nil }
        #expect(model.filters == filters && model.chart?.forecast == 90)
        let off = try #require(
            AccountPageModel(account: id, forecast: 0, session: session, defaults: defaults))
        off.start()
        await eventually("the chart") { off.chart != nil }
        #expect(off.chart != nil && off.chart?.forecast == nil)
        let (again, _) = try await open(id)
        #expect(again.filters == RegisterFilters() && again.chart?.forecast == 30)
    }

    @Test func theForecastIsRememberedForTheNextAccount() async throws {
        await ready()
        let id = try fed()
        let (model, _) = try await open(id)
        model.chart?.forecast = nil
        let (again, _) = try await open(id)
        #expect(again.chart?.forecast == nil && again.chart?.history == "3m")
        // A loan's choice is another one.
        let memory = ForecastMemory(defaults)
        #expect(memory.opening(try sampleAccount("checking")).forecast == nil)
        memory.remember(90, type: "loan")
        #expect(memory.opening(try sampleAccount("checking")).forecast == nil)
        #expect(memory.opening(try sampleAccount("property")).forecast == 90)
        let closed = try sampleAccount("loan", ["closed_at": "2026-12-01T00:00:00Z"])
        #expect(memory.opening(closed).forecast == nil)
    }

    @Test func theSelectionsTotalIsTheServers() async throws {
        await ready()
        let (model, shown) = try await open(try fed())
        let ids = Set((0..<3).compactMap { shown.rows[$0]?.id })
        model.select(.rows(ids))
        await eventually("the total") {
            if case .total(let totals) = model.totals { totals.count == 3 } else { false }
        }
        model.select(.allExcept([]))
        await eventually("everything") {
            if case .total(let totals) = model.totals {
                totals.count == model.total
            } else {
                false
            }
        }
    }
}
