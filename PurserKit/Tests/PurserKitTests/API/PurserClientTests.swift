import Foundation
import HTTPTypes
import OpenAPIRuntime
import PurserAPI
import Synchronization
import Testing

@testable import PurserKit

/// Answers every request the same way and remembers what was asked.
final class StubBackend: PurserBackend {
    private let answer: @Sendable (APIRequest) throws -> APIAnswer
    private let asked = Mutex<[APIRequest]>([])
    var requests: [APIRequest] { asked.withLock { $0 } }

    init(_ answer: @escaping @Sendable (APIRequest) throws -> APIAnswer) { self.answer = answer }

    convenience init(status: Int = 200, _ body: String, retryAfter: Int? = nil) {
        self.init { _ in
            APIAnswer(status: status, body: Data(body.utf8), retryAfter: retryAfter)
        }
    }

    func send(_ request: APIRequest) async throws -> APIAnswer {
        asked.withLock { $0.append(request) }
        return try answer(request)
    }
}

private let id = "5b0c1f9e-2d0a-4c55-9a71-3f0f6c1e8a01"

@Suite struct PurserClientTests {
    @Test func aTypedReadAsksTheBackend() async throws {
        let backend = StubBackend("{}")
        _ = try? await PurserClient(backend).api.balanceChart(
            path: .init(accountId: id), query: .init(history: ._3m, forecast: 30))
        #expect(
            backend.requests == [
                .get(
                    "/accounts/\(id)/charts/balance",
                    query: [("history", "3m"), ("forecast", "30")])
            ])
    }

    @Test func queryTextArrivesAsItWasMeant() async throws {
        let backend = StubBackend("{}")
        _ = try? await PurserClient(backend).api.searchTransactions(
            query: .init(q: "a+b & c=d/é"))
        let asked = try #require(backend.requests.first)
        #expect(asked.query.contains(URLQueryItem(name: "q", value: "a+b & c=d/é")))
    }

    @Test func aTypedWriteAndOneByHandAreTheSameRequest() async throws {
        let backend = StubBackend(status: 422, #"{"detail":"no"}"#)
        let purser = PurserClient(backend)
        _ = try? await purser.api.updateAccount(
            path: .init(accountId: id), body: .json(.init(minBalance: "250.00")))
        _ = try? await purser.write(
            .json("PATCH", "/accounts/\(id)", ["min_balance": "250.00"]))
        #expect(backend.requests.count == 2)
        #expect(backend.requests.first == backend.requests.last)
    }

    @Test func anUploadKeepsItsBytesAndContentType() async throws {
        let request = HTTPRequest(
            method: .post, scheme: nil, authority: nil, path: "/import/csv/preview",
            headerFields: [.contentType: "multipart/form-data; boundary=x"])
        let sent = try await APIRequest(request, body: HTTPBody("--x--"))
        #expect(
            sent.body
                == .data(Data("--x--".utf8), contentType: "multipart/form-data; boundary=x"))
    }

    @Test func everyWayOfAskingThrowsTheSameRefusal() async throws {
        let purser = PurserClient(
            StubBackend(status: 503, #"{"detail":"still loading"}"#, retryAfter: 2))
        let refusal = PurserError.refused(
            status: 503, code: nil, message: "still loading", retryAfter: 2)
        await #expect(throws: refusal) {
            try await purser.call { try await $0.listAccounts().ok.body.json }
        }
        await #expect(throws: refusal) {
            try await purser.get(.get("/accounts"), as: [String].self)
        }
        await #expect(throws: refusal) { try await purser.write(.json("POST", "/accounts", [:])) }
        #expect(try await purser.send(.get("/accounts")).status == 503)
    }

    @Test func aBackendsOwnErrorComesThrough() async throws {
        let purser = PurserClient(StubBackend { _ in throw PurserError.localNetworkDenied })
        await #expect(throws: PurserError.localNetworkDenied) {
            try await purser.call { try await $0.listAccounts() }
        }
    }

    @Test func cancellingIsNotAFailure() async throws {
        let purser = PurserClient(StubBackend { _ in throw CancellationError() })
        await #expect(throws: CancellationError.self) {
            try await purser.call { try await $0.listAccounts() }
        }
    }

    @Test func anAnswerOfAnotherShapeIsUnreadable() async throws {
        let purser = PurserClient(StubBackend(#"[{"id":7}]"#))
        let error = await #expect(throws: PurserError.self) {
            try await purser.call { try await $0.listAccounts().ok.body.json }
        }
        guard case .unreadable = error else {
            Issue.record("\(String(describing: error))")
            return
        }
    }

    @Test func anAnswerMayBeNull() async throws {
        let purser = PurserClient(StubBackend("null"))
        let terms = try await purser.call {
            try await $0.getLoanTerms(path: .init(accountId: id)).ok.body.json
        }
        #expect(terms == nil)
    }

    @MainActor @Test func aCallKeepsItsActor() async throws {
        var shown: [Components.Schemas.AccountOut]?
        try await PurserClient(StubBackend("[]")).call {
            shown = try await $0.listAccounts().ok.body.json
            MainActor.assertIsolated()
        }
        #expect(shown == [])
    }
}
