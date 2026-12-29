import Foundation
import PurserKit
import Synchronization
import Testing

/// What the synthetic server says next about charts, and what it was asked.
private final class ChartServer: Sendable {
    private let state = Mutex<(refusals: [String: APIAnswer], asked: [String])>(([:], []))
    let backend = SyntheticBackend(rows: 10)

    /// Refuses each request whose address has `part` in it, until `answer(part)`.
    func refuse(_ part: String, _ status: Int, code: String? = nil, retryAfter: Int? = nil) {
        let detail =
            code.map { #"{"detail":{"code":"\#($0)","message":"Checking new activity."}}"# }
            ?? #"{"detail":"The forecast is out of order."}"#
        let answer = APIAnswer(
            status: status, etag: nil, body: Data(detail.utf8), contentType: "application/json",
            retryAfter: retryAfter)
        state.withLock { $0.refusals[part] = answer }
    }

    func answer(_ part: String) { state.withLock { $0.refusals[part] = nil } }
    var asked: [String] { state.withLock { $0.asked } }

    fileprivate func refusal(_ request: APIRequest) -> APIAnswer? {
        state.withLock { state in
            state.asked.append(request.target)
            return state.refusals.first { request.target.contains($0.key) }?.value
        }
    }
}

extension ChartServer: PurserBackend {
    func send(_ request: APIRequest) async throws -> APIAnswer {
        if let refusal = refusal(request) { return refusal }
        return try await backend.send(request)
    }
}

@MainActor @Suite struct ChartLoaderTests {
    private let server = ChartServer()
    private let loader = ChartLoader()
    private let values = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)
    private let checking = ChartRequest.balance(
        account: "9e255631-51e4-429f-9095-87041f57c45f", history: "3m", forecast: 30)

    private func eventually(
        _ what: Comment, _ location: SourceLocation = #_sourceLocation, _ done: () -> Bool
    ) async {
        #expect(await happens(done), what, sourceLocation: location)
    }

    @Test func theLastChartStaysWhileTheNextLoads() async {
        let reads = Reads(backend: server, socket: nil)
        loader.load(checking, reads: reads, values: values)
        #expect(loader.isLoading && !loader.isStale)
        await eventually("the first chart") { loader.model != nil }
        #expect(loader.shown == checking && !loader.isStale)
        var longer = checking
        longer.history = "all"
        loader.load(longer, reads: reads, values: values)
        #expect(loader.isStale && loader.model != nil && !loader.isLoading)
        await eventually("the next chart") { loader.shown == longer }
        #expect(!loader.isStale)
    }

    @Test func aFailedForecastLeavesTheHistory() async {
        let reads = Reads(backend: server, socket: nil)
        server.refuse("forecast=30", 500)
        loader.load(checking, reads: reads, values: values)
        await eventually("the history alone") { loader.model != nil }
        #expect(loader.problem?.hasPrefix("Could not load the forecast: ") == true)
        #expect(server.asked.contains { $0.hasSuffix("charts/balance?history=3m") })
        server.answer("forecast=30")
        loader.tryAgain()
        await eventually("the whole chart") { loader.problem == nil }
        #expect(!loader.isStale)
    }

    @Test func nothingLoads() async {
        let reads = Reads(backend: server, socket: nil)
        server.refuse("charts", 500)
        loader.load(checking, reads: reads, values: values)
        await eventually("the sentence") {
            loader.problem?.hasPrefix("Could not load the balance chart: ") == true
        }
        #expect(loader.model == nil && !loader.isLoading)
        loader.load(.netWorth(range: nil), reads: reads, values: values)
        await eventually("the other sentence") {
            loader.problem?.hasPrefix("Could not load the net worth history: ") == true
        }
    }

    @Test func aBusyServerIsAskedAgainUntilItAnswers() async {
        let reads = Reads(backend: server, socket: nil)
        server.refuse("charts", 503, code: "forecast_updating", retryAfter: 1)
        loader.load(checking, reads: reads, values: values)
        // The same refusal three times over: only the first arrives as an answer.
        await eventually("asks again") { server.asked.count >= 3 }
        #expect(loader.problem == nil && loader.isLoading)
        server.answer("charts")
        await eventually("the chart") { loader.model != nil }
        let asked = server.asked.count
        try? await Task.sleep(for: .milliseconds(1300))
        #expect(server.asked.count == asked)
    }

    @Test func nothingIsAskedWhileOutOfSight() async {
        let reads = Reads(backend: server, socket: nil)
        server.refuse("charts", 503, code: "forecast_updating", retryAfter: 1)
        loader.load(checking, reads: reads, values: values)
        await eventually("the first question") { !server.asked.isEmpty }
        loader.isPaused = true
        // What was on its way may still arrive.
        try? await Task.sleep(for: .milliseconds(200))
        let asked = server.asked.count
        server.answer("charts")
        try? await Task.sleep(for: .milliseconds(1500))
        #expect(server.asked.count == asked && loader.model == nil)
        loader.isPaused = false
        await eventually("the chart") { loader.model != nil }
    }
}
