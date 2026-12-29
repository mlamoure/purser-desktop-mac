import Foundation
import Testing

@testable import PurserKit

@MainActor @Suite struct SelectionTotalsTests {
    private let backend = FakeBackend()
    private let clock = TestClock()
    private let query = [("account", "a1"), ("status", "posted"), ("q", "coffee")]

    private func totals(_ json: String) throws -> SelectionTotals {
        try Coding.decoder.decode(SelectionTotals.self, from: Data(json.utf8))
    }

    @Test func eachCurrencyStandsByItself() throws {
        let two = try totals(
            #"{"count":3,"totals":[{"currency":"EUR","total":"5.0000"},"#
                + #"{"currency":"USD","total":"-418.2000"}],"without_amount":2}"#)
        #expect(two.words(sampleValues) == "€5.00 · -$418.20 · 2 not added")
        let one = try totals(
            #"{"count":1,"totals":[{"currency":"USD","total":"0.0000"}],"without_amount":0}"#)
        #expect(one.words(sampleValues) == "$0.00")
    }

    @Test func namedRowsNeedOnlyTheirAccount() {
        let request = SelectionTotals.request(.rows(["b", "a"]), query: query)
        #expect(request.target == "/transactions/selection/totals?account=a1")
        #expect(request.body == .json(["transaction_ids": ["a", "b"]]))
    }

    @Test func selectAllSendsTheFiltersNotTheRows() {
        let all = SelectionTotals.request(.allExcept([]), query: query)
        #expect(
            all.target == "/transactions/selection/totals?account=a1&status=posted&q=coffee")
        #expect(all.body == .json([:]))
        let most = SelectionTotals.request(.allExcept(["x"]), query: query)
        #expect(most.body == .json(["excluded_ids": ["x"]]))
    }

    private func answerCount() {
        backend.answer { request in
            guard case .json(let body) = request.body,
                case .array(let ids) = body["transaction_ids"]
            else { return APIAnswer(status: 422, body: Data("{}".utf8)) }
            return APIAnswer(
                status: 200,
                body: Data(#"{"count":\#(ids.count),"totals":[],"without_amount":0}"#.utf8))
        }
    }

    private func total(_ totaller: SelectionTotaller) -> Int? {
        if case .total(let total) = totaller.state { total.count } else { nil }
    }

    @Test func itAsksOnceTheSelectionRests() async {
        answerCount()
        let totaller = SelectionTotaller(client: PurserClient(backend), clock: clock)
        totaller.show(.rows(["a"]), query: query)
        #expect(totaller.state == .adding)
        totaller.show(.rows(["a", "b"]), query: query)
        totaller.show(.rows(["a", "b", "c"]), query: query)
        await clock.pass(SelectionTotaller.pause)
        await eventually("the total") { total(totaller) == 3 }
        #expect(backend.requests.count == 1)
        // The same selection is not asked for again until the list changes.
        totaller.show(.rows(["a", "b", "c"]), query: query)
        #expect(clock.waits.isEmpty)
        totaller.again()
        await clock.pass(SelectionTotaller.pause)
        await eventually("asked again") { backend.requests.count == 2 }
        totaller.show(.rows([]), query: query)
        #expect(totaller.state == .none)
    }

    @Test func aFailureSaysWhatFailed() async {
        backend.answer(#"{"detail":{"code":"x","message":"Try later."}}"#, status: 422)
        let totaller = SelectionTotaller(client: PurserClient(backend), clock: clock)
        totaller.show(.rows(["a"]), query: query)
        await clock.pass(SelectionTotaller.pause)
        await eventually("the failure") {
            totaller.state == .failed("Could not add up the selection: Try later.")
        }
    }
}
