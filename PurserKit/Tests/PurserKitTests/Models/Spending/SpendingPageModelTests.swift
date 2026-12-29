import Foundation
import Synchronization
import Testing

@testable import PurserKit

/// Spending over the synthetic household, without a view.
@MainActor @Suite(.serialized) struct SpendingPageModelTests {
    private let session: AppSession
    private let household: SyntheticBackend
    private let asked = Asked()

    /// The requests of the page, and whether they fail.
    private final class Asked: Sendable {
        let paths = Mutex<[String]>([])
        let fails = Mutex(false)
    }

    init() async throws {
        household = SyntheticBackend(rows: 200)
        for path in ["/charts/spending", "/spending/summary"] {
            let answer = try #require(household.handler(of: path))
            household.answer(path) { [asked] request in
                asked.paths.withLock {
                    $0.append(
                        path + "?"
                            + request.query.map { "\($0.name)=\($0.value ?? "")" }
                            .joined(separator: "&"))
                }
                if asked.fails.withLock({ $0 }) {
                    throw SyntheticRefusal(status: 500, sentence: "The ledger is locked.")
                }
                return try answer(request)
            }
        }
        session = AppSession(household: household)
        session.start()
        await eventually("the session") {
            session.today != nil && !session.accounts.isEmpty && session.person != nil
        }
    }

    private func open(_ query: SpendingQuery = SpendingQuery()) async throws -> SpendingPageModel {
        let model = try #require(SpendingPageModel(query: query, session: session))
        model.start()
        await eventually("the page") { !model.rows.isEmpty && model.chart != nil }
        return model
    }

    private func count(_ part: String) -> Int {
        asked.paths.withLock { $0.count { $0.contains(part) } }
    }

    @Test func thisMonthIsTheServersAndNotTheMacs() async throws {
        let model = try await open()
        #expect(model.range?.end == session.today)
        #expect(model.periodWords == "December 1 to 26, 2026")
        #expect(model.tiles.map(\.label) == ["Income", "Spending", "Left over"])
        #expect(model.tiles[1].detail?.hasSuffix("than November") == true)
        #expect(model.chart?.steps.count == 12)
        #expect(model.rows.last?.kind == .total)
        #expect(!model.isEmpty && model.problem == nil)
    }

    @Test(arguments: SpendingPeriod.presets)
    func everyPeriodIsRead(_ period: SpendingPeriod) async throws {
        let model = try await open()
        model.choose(period)
        await eventually("\(period.label)") {
            !model.figuresAreStale && !model.chartIsStale && model.problem == nil
        }
        #expect(model.query.period == period)
    }

    @Test func customDatesStartAsThoseOnScreenAndABackwardsRangeIsNotRead() async throws {
        let model = try await open()
        model.chooseCustomDates()
        #expect(model.customDates?.start.iso == "2026-12-01")
        #expect(model.customDates?.end.iso == "2026-12-26")
        await eventually("the first custom dates") { !model.figuresAreStale }
        let reads = count("")
        let shown = model.tiles
        let end = LedgerDay("2026-12-26")!
        model.setCustomDates(from: end.adding(days: 4), to: end)
        #expect(model.datesProblem == "The first day is after the last day.")
        #expect(model.customDates?.start.iso == "2026-12-30")
        #expect(model.query.period == .custom(LedgerDay("2026-12-01")!, end))
        try await Task.sleep(for: .milliseconds(50))
        #expect(count("") == reads && model.tiles == shown && !model.figuresAreStale)
        model.setCustomDates(from: LedgerDay("2026-12-10")!, to: end)
        #expect(model.datesProblem == nil)
        await eventually("the days asked for") { !model.figuresAreStale }
        #expect(model.periodWords == "December 10 to 26, 2026")
        // Another period forgets what was typed.
        model.setCustomDates(from: end.adding(days: 1), to: end)
        model.choose(.lastMonth)
        #expect(model.datesProblem == nil && model.customDates == nil)
    }

    @Test func whatWasReadStaysUntilTheNextIsThere() async throws {
        let model = try await open()
        let shown = model.tiles
        model.choose(.thisYear)
        #expect(model.figuresAreStale && model.isStale(.categories) && model.tiles == shown)
        await eventually("the year") { !model.figuresAreStale }
        #expect(model.tiles != shown)
    }

    @Test func aFailedReadKeepsWhatIsThereAndCanBeTriedAgain() async throws {
        let model = try await open()
        let shown = model.rows
        asked.fails.withLock { $0 = true }
        model.choose(.lastMonth)
        await eventually("the failure") { model.problem != nil }
        #expect(model.problem?.contains("The ledger is locked") == true)
        #expect(model.rows == shown && model.figuresAreStale)
        asked.fails.withLock { $0 = false }
        model.tryAgain()
        await eventually("November") { model.problem == nil && !model.figuresAreStale }
        #expect(model.rows != shown)
    }

    @Test func aCategoryIsReadWhenItIsOpened() async throws {
        let model = try await open()
        let housing = "expenses.housing"
        func lines() -> [SpendingRow] { model.rows.first { $0.id == housing }?.children ?? [] }
        #expect(lines().map(\.kind) == [.note] && count("category=\(housing)") == 0)
        model.open(housing)
        await eventually("what is under it") { lines().contains { $0.kind == .own } }
        #expect(lines().first?.name == "Housing (not in a sub-category)")
        // It stays open in another period, and is read for that.
        model.choose(.lastMonth)
        await eventually("November") {
            !model.figuresAreStale && lines().contains { $0.kind != .note }
        }
        model.close(housing)
        #expect(lines().map(\.kind) == [.note])
    }

    @Test func anAccountThatIsLeftOutChangesEveryFigure() async throws {
        let model = try await open()
        await eventually("the accounts") { !model.accounts.isEmpty }
        let shown = model.tiles
        let account = try #require(model.accounts.first { $0.name == "Everyday Checking" })
        model.query.accounts.set(.accounts, account.id, on: false)
        await eventually("without it") { !model.figuresAreStale && !model.chartIsStale }
        #expect(model.tiles != shown && model.problem == nil)
        let row = try #require(model.rows.first)
        guard case .transactionsMatching(let filters)? = model.transactions(of: row) else {
            Issue.record("no transactions of \(row.name)")
            return
        }
        #expect(filters.accounts == model.query.accounts)
    }

    @Test func aRowLeadsToTheTransactionsItAddsUp() async throws {
        let model = try await open(SpendingQuery(view: .payees))
        func link(_ row: SpendingRow?) -> String? {
            row.flatMap { model.transactions(of: $0)?.webPath }
        }
        let days = "start=2026-12-01&end=2026-12-26"
        #expect(link(model.rows.last) == "/transactions?category=expenses&\(days)")
        let payee = try #require(model.rows.first { $0.kind != .payee(nil) })
        #expect(link(payee)?.hasPrefix("/transactions?payee=") == true)
        #expect(model.rows.first { $0.kind == .payee(nil) }.map { link($0) == nil } ?? true)
        model.query.view = .categories
        await eventually("the categories") {
            model.rows.contains { $0.id == "expenses.housing" }
        }
        #expect(
            link(model.rows.first { $0.id == "expenses.housing" })
                == "/transactions?category=expenses.housing&\(days)")
    }

    @Test func payeesAreReadForTheOneWhoLooksAtThem() async throws {
        let model = try await open()
        #expect(count("group_by=payee") == 0)
        model.query.view = .payees
        await eventually("the payees") { !model.rows.isEmpty }
        await eventually("the earlier ones") { model.rows.contains { $0.change != nil } }
        #expect(count("group_by=payee") == 2)
        #expect(model.leftOut == nil)
    }

    @Test func theChartFollowsItsCategoryAndOpensAMonth() async throws {
        let model = try await open(SpendingQuery(category: "expenses.housing"))
        await eventually("the names") { model.chartCategories.count > 1 }
        #expect(model.chart?.summary.hasPrefix("Housing by month") == true)
        #expect(model.chartCategories.contains { $0.name == "Housing" })
        // Without any spending in these months it is still the one that is chosen.
        model.query.category = "expenses.gifts"
        #expect(model.chartCategories.first?.id == "expenses.gifts")
        model.query.category = nil
        model.chooseMonth(of: LedgerDay("2026-11-01")!)
        #expect(model.query.period == .lastMonth)
        model.chooseMonth(of: LedgerDay("2026-10-01")!)
        await eventually("October") { !model.figuresAreStale && !model.chartIsStale }
        #expect(model.periodWords == "October 2026")
        #expect(model.step(forward: true) == .lastMonth)
    }

    @Test func theAgentIsAskedAboutAPartOfTheChart() async throws {
        let model = try await open()
        let housing = try #require(model.rows.first { $0.id == "expenses.housing" })
        let anchor = try #require(model.anchor(of: housing))
        #expect(anchor.label == "Housing · December 1 to 26, 2026")
        #expect(
            anchor.anchor
                == [
                    "kind": "chart", "chart": "spending", "category": "expenses.housing",
                    "range": ["start": "2026-12-01", "end": "2026-12-26"],
                    "series": ["Housing"],
                ])
        #expect(
            model.chartAnchor?.label
                == "Chart · Spending by month · January 2026 to December 2026")
        let client = try #require(session.client)
        let place = try await client.destination(of: anchor)
        #expect(
            place
                == .page(
                    .spending(
                        matching: SpendingQuery(
                            period: .custom(
                                LedgerDay("2026-12-01")!, LedgerDay("2026-12-26")!),
                            category: "expenses.housing"))))
    }

    @Test func aHouseholdWithoutSpendingSaysSo() async throws {
        let session = AppSession(household: SyntheticBackend(rows: 0, scene: .empty))
        session.start()
        await eventually("the day") { session.today != nil }
        let model = try #require(SpendingPageModel(session: session))
        model.start()
        await eventually("the page") { model.isEmpty }
        #expect(model.rows.isEmpty)
    }
}
