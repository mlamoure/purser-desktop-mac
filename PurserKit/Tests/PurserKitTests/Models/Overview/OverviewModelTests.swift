import Foundation
import PurserAPI
import Synchronization
import Testing

@testable import PurserKit

@MainActor @Suite struct OverviewModelTests {
    private let today = LedgerDay("2026-12-26")

    private func model(
        _ backend: SyntheticBackend, isAdministrator: Bool = true
    ) -> (OverviewModel, Reads) {
        let reads = Reads(backend: backend, socket: nil)
        let model = OverviewModel(reads: reads, values: american)
        model.update(today: today, values: american, isAdministrator: isAdministrator)
        return (model, reads)
    }

    @Test func everyGroupShowsTheServersAnswers() async throws {
        let (model, _) = model(SyntheticBackend(rows: 20))
        await eventually("reads everything") {
            model.coming.value != nil && model.recent.value != nil && model.attention.value != nil
                && model.unvested.value??.netWorth != nil && model.budget.value??.text != nil
                && model.forecasts.count == 2 && !model.setup.steps.isEmpty
        }
        let coming = try #require(model.coming.value)
        #expect(coming.count == 8 && coming == coming.sorted { $0.day! < $1.day! })
        #expect(coming.allSatisfy { $0.accountID != nil })
        #expect(model.recent.value?.count == 8 && model.recent.value?[0].name == "Exxon")
        #expect(
            model.budget.value??.text == "Budget: $3,430.55 of $2,175.00, $1,255.55 over")
        // The lowest day ahead, not the lowest of the chart with its history ($2,095.00).
        #expect(
            model.forecasts.map(\.text) == [
                "Checking stays above $9,864.31 for the next 30 days.",
                "Everyday Checking stays above $24,234.87 for the next 30 days.",
            ])
        #expect(model.setup.steps.map(\.kind) == [.key, .feed, .agent])
        #expect(model.coming.problem == nil && model.schedulesProblem == nil)
    }

    @Test func anEstimatedSchedulesAmountsAreEstimates() async throws {
        let backend = SyntheticBackend(rows: 20)
        let first = try recorded("Overview/coming")["items"]?.elements.first
        let id = try #require(first?["schedule_id"]?.stringValue)
        backend.answer("/schedules") { _ in
            try .synthetic([["id": .string(id), "amount_type": "estimated"]])
        }
        let (model, _) = model(backend)
        await eventually("marks it") {
            model.coming.value?.map(\.isEstimate) == [true] + Array(repeating: false, count: 7)
        }
        #expect(model.coming.value?[0].amountText(american).hasPrefix("≈ ") == true)
    }

    @Test func aMemberReadsNoSetup() async throws {
        let backend = SyntheticBackend(rows: 20, scene: .member)
        let asked = Mutex(false)
        for path in ["/config", "/tokens"] {
            backend.answer(path) { _ in
                asked.withLock { $0 = true }
                return try .synthetic([])
            }
        }
        let (model, _) = model(backend, isAdministrator: false)
        await eventually("reads the rest") { model.recent.value != nil }
        #expect(model.setup.steps.isEmpty && !asked.withLock { $0 })
    }

    @Test func oneFailedReadLeavesTheOthers() async throws {
        let backend = SyntheticBackend(rows: 20, scene: .failedRead)
        let (model, _) = model(backend)
        await eventually("says what failed") { model.recent.problem != nil }
        #expect(
            model.recent.problem?.hasPrefix("Could not load recent transactions: ") == true)
        #expect(model.recent.value == nil)
        await eventually("shows the others") {
            model.coming.value?.count == 8 && model.attention.value != nil
        }
        #expect(model.coming.problem == nil)
        backend.answer("/transactions", fixture: "Overview/recent")
        model.tryAgain(.recent)
        await eventually("reads again") {
            model.recent.value?.count == 8 && model.recent.problem == nil
        }
    }

    @Test func anEmptyLedgerIsNoFailure() async throws {
        let (model, _) = model(SyntheticBackend(rows: 20, scene: .empty))
        await eventually("reads everything") {
            model.recent.value == [] && model.coming.value == []
                && model.attention.value?.clearLine == "All clear."
                && !model.setup.steps.isEmpty
        }
        #expect(model.forecasts.isEmpty && model.unvested.value == .some(nil))
        #expect(model.budget.value == .some(nil) || model.budget.isLoading)
    }

    @Test func aNewBankAccountIsNamed() async throws {
        let (model, _) = model(SyntheticBackend(rows: 20, scene: .newAccounts))
        await eventually("reads the bank's accounts") { !model.setup.newAccounts.isEmpty }
        #expect(model.setup.isFinished)
        #expect(
            model.setup.newAccounts.map(\.name) == ["Everyday Checking", "Rainy Day Savings"])
        #expect(model.setup.newAccounts.allSatisfy { $0.bank == "Woodgrove Bank" })
        #expect(model.setup.newAccounts.allSatisfy { !$0.connection.isEmpty })
    }

    @Test func severalActiveBudgetsAreNoneOfThem() async throws {
        let backend = SyntheticBackend(rows: 20)
        let budgets = try recorded("Overview/budgets").elements
        let two = JSONValue.array(budgets + [budgets[0].with(["id": "another"])])
        let (model, reads) = model(backend)
        await eventually("reads the budget") { model.budget.value??.isOver == true }
        backend.answer("/budgets") { _ in try .synthetic(two) }
        reads.refresh("/budgets")
        await eventually("drops the line") { model.budget.value == .some(nil) }
    }

    @Test func aChangeElsewhereArrives() async throws {
        let backend = SyntheticBackend(rows: 20)
        let (model, reads) = model(backend)
        await eventually("shows the first") { model.recent.value?.count == 8 }
        let page = try recorded("Overview/recent")
        let rows = try #require(page["items"]?.elements)
        let changed = page.with([
            "items": .array([rows[0].with(["payee": "Fourth Coffee"])] + rows.dropFirst())
        ])
        backend.answer("/transactions") { _ in try .synthetic(changed) }
        // Out of sight it reads nothing; back in sight it catches up.
        model.isPaused = true
        reads.refresh("/transactions")
        try await Task.sleep(for: .milliseconds(80))
        #expect(model.recent.value?[0].name == "Exxon")
        model.isPaused = false
        await eventually("shows the change") { model.recent.value?[0].name == "Fourth Coffee" }
        #expect(model.recent.value?[0].id == rows[0]["id"]?.stringValue)
    }

    @Test func anotherDayLooksThirtyDaysAheadOfIt() async throws {
        let backend = SyntheticBackend(rows: 20)
        let asked = Mutex<[String]>([])
        backend.answer("/transactions") { request in
            if let end = request.query.first(where: { $0.name == "end" })?.value {
                asked.withLock { $0.append(end) }
            }
            return .synthetic(try SyntheticBackend.fixture("Overview/coming"))
        }
        let (model, _) = model(backend)
        await eventually("reads from today") { asked.withLock { $0.contains("2027-01-25") } }
        model.update(today: today?.adding(days: 1), values: american, isAdministrator: true)
        await eventually("reads from tomorrow") { asked.withLock { $0.contains("2027-01-26") } }
    }
}
