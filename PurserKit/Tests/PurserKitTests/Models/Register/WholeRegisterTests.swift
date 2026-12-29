import Foundation
import Synchronization
import Testing

@testable import PurserKit

/// Reading every row a list's filters match, for paper and files.
@Suite struct WholeRegisterTests {
    private let backend = FakeBackend()
    private let query = [("account", "a1"), ("status", "posted")]

    private func isTotals(_ request: APIRequest) -> Bool {
        request.path == "/transactions/selection/totals"
    }

    private func totals(_ count: Int) -> APIAnswer {
        APIAnswer(
            status: 200,
            body: Data(
                (#"{"count":\#(count),"totals":[{"currency":"USD","total":"-7.1200"}],"#
                    + #""without_amount":0}"#).utf8))
    }

    private func answer(count: Int) {
        let register = PagedRegister(count: count)
        backend.answer { isTotals($0) ? totals(count) : try register.answer($0) }
    }

    private func sent(_ name: String) -> [String?] {
        backend.requests.filter { !isTotals($0) }.map { request in
            request.query.first { $0.name == name }?.value
        }
    }

    @Test func everyRowIsReadInItsOrderWithTheServersTotal() async throws {
        answer(count: 450)
        let steps = Mutex<[Int]>([])
        let whole = try await WholeRegister.read(
            client: PurserClient(backend), query: query, order: RegisterOrder()
        ) { read, total in
            #expect(total == 450)
            steps.withLock { $0.append(read) }
        }
        #expect(whole.rows.map(\.id) == (0..<450).map { "t\($0)" })
        #expect(whole.totals.words(sampleValues) == "-$7.12")
        #expect(steps.withLock { $0 } == [200, 400, 450])
        #expect(sent("after") == [nil, "c200", "c400"])
        #expect(backend.requests.last?.body == .json([:]))
    }

    @Test func anotherOrderIsReadByOffset() async throws {
        answer(count: 401)
        let whole = try await WholeRegister.read(
            client: PurserClient(backend), query: query,
            order: RegisterOrder(.payee, ascending: true))
        #expect(whole.rows.count == 401)
        #expect(
            sent("offset") == ["0", "200", "400"] && sent("sort") == ["payee", "payee", "payee"])
    }

    @Test func anEmptyListIsOneRequestAndItsTotal() async throws {
        answer(count: 0)
        let whole = try await WholeRegister.read(
            client: PurserClient(backend), query: query, order: RegisterOrder())
        #expect(whole.rows.isEmpty && backend.requests.count == 2)
    }

    @Test func aListThatChangedIsReadAgain() async throws {
        let counts = Mutex(0)
        let register = PagedRegister(count: 250)
        backend.answer { request in
            guard isTotals(request) else { return try register.answer(request) }
            // A row came between the last page and the total, and went again.
            return totals(
                counts.withLock {
                    $0 += 1
                    return $0
                } == 1 ? 251 : 250)
        }
        let whole = try await WholeRegister.read(
            client: PurserClient(backend), query: query, order: RegisterOrder())
        #expect(whole.rows.count == 250 && counts.withLock { $0 } == 2)
    }

    @Test func aListThatNeverRestsFailsInsteadOfLeavingRowsOut() async {
        let register = PagedRegister(count: 250)
        backend.answer { isTotals($0) ? totals(251) : try register.answer($0) }
        await #expect(throws: WholeRegister.Changed.self) {
            try await WholeRegister.read(
                client: PurserClient(backend), query: query, order: RegisterOrder())
        }
    }

    @Test func aPageThatFailsFailsTheWhole() async {
        let register = PagedRegister(count: 450)
        backend.answer { request in
            if request.query.contains(where: { $0.name == "after" }) {
                return APIAnswer(status: 503, body: Data("{}".utf8))
            }
            return try register.answer(request)
        }
        await #expect(throws: PurserError.self) {
            try await WholeRegister.read(
                client: PurserClient(backend), query: query, order: RegisterOrder())
        }
    }

    @Test func cancellingStopsTheReading() async {
        answer(count: 50_000)
        let work = Task {
            try await WholeRegister.read(
                client: PurserClient(backend), query: query, order: RegisterOrder()
            ) { read, _ in
                if read == 600 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(backend.requests.count == 3)
    }
}
