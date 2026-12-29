import Foundation
import Synchronization

@testable import PurserKit

/// A sign-in without a server. The test plays the server on each socket the app opens.
final class FakeLink: LiveLink {
    private struct State {
        var generation = 1
        var isOver = false
        var refusal: Int?
        var channels: [FakeChannel] = []
        var renewals: [Int] = []
        var listeners: [AsyncStream<Credential?>.Continuation] = []
    }
    private let state = Mutex(State())

    /// Every socket so far, the refused ones included.
    var channels: [FakeChannel] { state.withLock { $0.channels } }
    /// The generations the app asked to replace.
    var renewals: [Int] { state.withLock { $0.renewals } }

    /// Answers the next sockets with this status instead of opening them. Nil opens them.
    func refuse(with status: Int?) { state.withLock { $0.refusal = status } }

    /// A request refreshed the token.
    func renew() {
        let (listeners, credential) = state.withLock { state in
            state.generation += 1
            return (state.listeners, Self.credential(state.generation))
        }
        for listener in listeners { listener.yield(credential) }
    }

    /// The server will refuse the next refresh.
    func endSignIn() { state.withLock { $0.isOver = true } }

    func open() -> any LiveChannel {
        state.withLock { state in
            let channel = FakeChannel(refusal: state.refusal)
            state.channels.append(channel)
            return channel
        }
    }

    func credential() async throws -> Credential {
        try state.withLock { state in
            if state.isOver { throw PurserError.signedOut("") }
            return Self.credential(state.generation)
        }
    }

    func unauthorized(generation: Int) async throws -> Credential {
        let isNew = try state.withLock { state in
            state.renewals.append(generation)
            if state.isOver { throw PurserError.signedOut("") }
            return state.generation != generation
        }
        if !isNew { renew() }
        return try await credential()
    }

    var credentials: AsyncStream<Credential?> {
        AsyncStream { listener in
            state.withLock { state in
                state.listeners.append(listener)
                listener.yield(Self.credential(state.generation))
            }
        }
    }

    private static func credential(_ generation: Int) -> Credential {
        Credential(token: "token-\(generation)", generation: generation)
    }
}

/// One socket of a `FakeLink`.
final class FakeChannel: LiveChannel {
    private struct State {
        var sent: [JSONValue] = []
        var closeCode: Int?
        var isClosedByApp = false
    }
    private let state = Mutex(State())
    private let inbox: AsyncStream<String>
    private let arrivals: AsyncStream<String>.Continuation
    let status: Int?

    init(refusal: Int?) {
        (inbox, arrivals) = AsyncStream.makeStream()
        status = refusal ?? 101
        if refusal != nil { arrivals.finish() }
    }

    /// Every frame the app sent.
    var sent: [JSONValue] { state.withLock { $0.sent } }
    var closeCode: Int? { state.withLock { $0.closeCode } }
    var isClosedByApp: Bool { state.withLock { $0.isClosedByApp } }

    /// The frames of one type.
    func sent(_ type: JSONValue) -> [JSONValue] { sent.filter { $0["type"] == type } }

    func answer(_ frame: String) { arrivals.yield(frame) }

    func end(_ code: Int? = nil) {
        state.withLock { $0.closeCode = code }
        arrivals.finish()
    }

    func send(_ text: String) async throws {
        let frame = try Coding.decoder.decode(JSONValue.self, from: Data(text.utf8))
        state.withLock { $0.sent.append(frame) }
    }

    func receive() async throws -> String {
        var iterator = inbox.makeAsyncIterator()
        guard let text = await iterator.next() else { throw URLError(.networkConnectionLost) }
        return text
    }

    func close() {
        state.withLock { $0.isClosedByApp = true }
        arrivals.finish()
    }
}

/// REST, answered by the test.
final class FakeBackend: PurserBackend {
    private struct State {
        var requests: [APIRequest] = []
        var answer: @Sendable (APIRequest) async throws -> APIAnswer = { _ in
            APIAnswer(status: 200, body: Data(#"{"n":"rest"}"#.utf8))
        }
    }
    private let state = Mutex(State())

    var requests: [APIRequest] { state.withLock { $0.requests } }
    func reads(_ path: String) -> Int { requests.count { $0.path == path } }

    func answer(_ answer: @escaping @Sendable (APIRequest) async throws -> APIAnswer) {
        state.withLock { $0.answer = answer }
    }

    func answer(_ body: String, status: Int = 200) {
        answer { _ in APIAnswer(status: status, body: Data(body.utf8)) }
    }

    func send(_ request: APIRequest) async throws -> APIAnswer {
        let answer = state.withLock { state in
            state.requests.append(request)
            return state.answer
        }
        return try await answer(request)
    }
}
