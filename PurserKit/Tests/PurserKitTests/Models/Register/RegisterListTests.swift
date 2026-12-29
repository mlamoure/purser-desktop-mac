import Foundation
import Testing

@testable import PurserKit

@MainActor @Suite struct RegisterListTests {
    private let bench = LiveBench(hasSocket: false)

    /// What the table was handed.
    private final class Shown {
        var pages: [RegisterList.Page] = []
        var failures: [Range<Int>] = []
    }

    private func open(
        _ order: RegisterOrder = RegisterOrder(), count: Int = 50_000
    ) async throws -> (RegisterList, Shown) {
        let first = PagedRegister(count: count)
        bench.backend.answer { try first.answer($0) }
        let list = RegisterList(
            reads: try #require(bench.reads), query: [("account", "a1")], order: order)
        let shown = Shown()
        list.onPage = { shown.pages.append($0) }
        list.onFailure = { range, _ in shown.failures.append(range) }
        list.start()
        await eventually("the first rows") { shown.pages.count == 1 }
        return (list, shown)
    }

    private func sent(_ name: String) -> [String?] {
        bench.backend.requests.map { request in request.query.first { $0.name == name }?.value }
    }

    @Test func aLargeRegisterReadsOnlyThePagesInView() async throws {
        let (list, shown) = try await open()
        #expect(shown.pages[0].total == 50_000 && shown.pages[0].rows.count == RegisterList.head)
        list.read(49_800..<50_000)
        await eventually("the last page") { shown.pages.count == 2 }
        #expect(shown.pages[1].offset == 49_800)
        #expect(shown.pages[1].rows.last?.id == "t49999")
        #expect(bench.backend.requests.count == 2)
        #expect(sent("limit") == ["50", "200"])
    }

    @Test func aPageThatFollowsOneReadGoesByTheCursor() async throws {
        let (list, shown) = try await open()
        list.read(50..<250)
        await eventually("the second page") { shown.pages.count == 2 }
        #expect(sent("after") == [nil, "c50"] && sent("offset") == ["0", nil])
        // Its answer has no total: the one before stands.
        #expect(shown.pages[1].total == 50_000 && shown.pages[1].rows.first?.id == "t50")
        list.read(1_000..<1_200)
        await eventually("a page further on") { shown.pages.count == 3 }
        #expect(sent("after").last == .some(nil) && sent("offset").last == "1000")
    }

    @Test func anotherOrderPagesByOffset() async throws {
        let (list, shown) = try await open(RegisterOrder(.payee, ascending: true))
        list.read(50..<250)
        await eventually("the second page") { shown.pages.count == 2 }
        #expect(sent("sort") == ["payee", "payee"] && sent("direction") == ["asc", "asc"])
        #expect(sent("after") == [nil, nil] && sent("offset") == ["0", "50"])
        #expect(shown.failures.isEmpty)
    }

    @Test func aChangeReadsAnOldPageAgain() async throws {
        let (list, shown) = try await open()
        for start in stride(from: 1_000, to: 3_000, by: 200) {
            list.read(start..<start + 200)
            await eventually("page \(start)") { shown.pages.last?.offset == start }
        }
        let before = bench.backend.requests.count
        var changed = PagedRegister(count: 50_000)
        changed.renamed[1_005] = "Contoso"
        bench.backend.answer { [changed] in try changed.answer($0) }
        // The page of row 1005 is no longer watched.
        list.note(ChangeNotice(rows: [.init(type: "transaction", id: "T1005")]))
        await eventually("the old page again") { shown.pages.last?.offset == 1_000 }
        #expect(bench.backend.requests.count == before + 1)
        #expect(shown.pages.last?.previous?[5].payee == "Payee 1005")
        #expect(shown.pages.last?.rows[5].payee == "Contoso")
        #expect(list.row("t1005")?.payee == "Contoso")
        list.note(ChangeNotice(rows: [.init(type: "transaction", id: "elsewhere")]))
        try await Task.sleep(for: .milliseconds(60))
        #expect(bench.backend.requests.count == before + 1)
    }

    @Test func aPageThatFailsSaysWhich() async throws {
        let (list, shown) = try await open()
        bench.backend.answer(#"{"detail":{"code":"x","message":"No."}}"#, status: 500)
        list.read(400..<600)
        await eventually("the failure") { shown.failures == [400..<600] }
        #expect(shown.pages.count == 1)
    }

    @Test func aRowsPlaceIsTheCountOfNewerDays() throws {
        let day = try #require(LedgerDay("2026-12-10"))
        let request = RegisterPlace.newerRows(
            than: day, filters: RegisterFilters(), account: "a1", today: LedgerDay("2026-12-13"))
        #expect(request.target.contains("start=2026-12-11"))
        #expect(request.target.hasSuffix("limit=1"))
        let later = RegisterFilters(dates: DayRange(start: LedgerDay("2026-12-12")))
        #expect(
            RegisterPlace.newerRows(than: day, filters: later, account: "a1", today: nil).target
                .contains("start=2026-12-12"))
        #expect(RegisterPlace.row("t1", account: "a1").target == "/transactions/t1?account=a1")
    }
}
