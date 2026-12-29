import Foundation
import Network

/// How the browser came back from signing in.
enum SignInCallback: Equatable {
    case code(String)
    /// The person said no, or the server did.
    case refused

    enum Problem: Error { case notOurs }

    /// Reads a request line (`GET /callback?code=…&state=…&iss=… HTTP/1.1`). Throws unless it
    /// answers this sign-in: `state` is ours, and `iss` is the server the app connected to
    /// (RFC 9207), not another one the browser was sent to.
    init(requestLine: String, state: String, issuer: ServerAddress) throws {
        let parts = requestLine.split(separator: " ")
        guard parts.count == 3, parts[0] == "GET",
            let target = URLComponents(string: String(parts[1])), target.path == "/callback"
        else { throw Problem.notOurs }
        func value(_ name: String) -> String? {
            let values = (target.queryItems ?? []).filter { $0.name == name }
            return values.count == 1 ? values[0].value : nil
        }
        guard value("state") == state, let iss = value("iss"),
            (try? ServerAddress(iss)) == issuer
        else { throw Problem.notOurs }
        if let code = value("code"), !code.isEmpty {
            self = .code(code)
        } else {
            self = .refused
        }
    }
}

/// Waits on 127.0.0.1, any free port, for the browser to come back (RFC 8252). No other machine
/// can reach it.
final class LoopbackListener: Sendable {
    let redirectURI: String
    private let listener: NWListener
    private let callbacks: AsyncStream<SignInCallback>

    init(
        state: String, issuer: ServerAddress, patience: Duration = .seconds(5)
    ) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let (callbacks, found) = AsyncStream.makeStream(of: SignInCallback.self)
        listener.newConnectionHandler = { connection in
            Self.answer(connection, patience) { line in
                let callback = try? SignInCallback(requestLine: line, state: state, issuer: issuer)
                // Anything else (an icon, a probe) is answered and the wait goes on.
                if let callback { found.yield(callback) }
                return callback
            }
        }
        let states = AsyncStream<NWListener.State> { states in
            listener.stateUpdateHandler = { states.yield($0) }
            listener.start(queue: .global(qos: .userInitiated))
        }
        for await state in states {
            if case .ready = state { break }
            if case .failed(let error) = state { throw error }
        }
        guard let port = listener.port?.rawValue, port != 0 else { throw CancellationError() }
        self.listener = listener
        self.callbacks = callbacks
        redirectURI = "http://127.0.0.1:\(port)/callback"
    }

    deinit { listener.cancel() }

    /// The first callback that answers this sign-in. Nil when none came within `limit`.
    func callback(within limit: Duration) async throws -> SignInCallback? {
        defer { listener.cancel() }
        let callbacks = callbacks
        let first = await withTaskGroup(of: SignInCallback?.self) { group in
            group.addTask { await callbacks.first { _ in true } }
            group.addTask {
                try? await Task.sleep(for: limit)
                return nil
            }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
        try Task.checkCancellation()
        return first
    }

    private static func answer(
        _ connection: NWConnection, _ patience: Duration,
        _ read: @escaping @Sendable (String) -> SignInCallback?
    ) {
        let queue = DispatchQueue(label: "io.github.mlamoure.Purser.callback")
        connection.start(queue: queue)
        // A browser may open a connection and never use it.
        queue.asyncAfter(deadline: .now() + (patience / .seconds(1))) { connection.cancel() }

        @Sendable func receive(_ received: Data) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) {
                data, _, isComplete, error in
                let received = received + (data ?? Data())
                guard received.range(of: Data("\r\n\r\n".utf8)) != nil else {
                    if isComplete || error != nil || received.count > 65_536 {
                        connection.cancel()
                    } else {
                        receive(received)
                    }
                    return
                }
                let line = String(decoding: received.prefix { $0 != 13 }, as: UTF8.self)
                let (status, words) =
                    switch read(line) {
                    case .code: ("200 OK", "You can close this tab and return to Purser.")
                    case .refused:
                        ("200 OK", "Sign-in was cancelled. Return to Purser to try again.")
                    case nil: ("404 Not Found", "This is not a Purser sign-in.")
                    }
                let answer =
                    "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\n"
                    + "Content-Length: \(words.utf8.count)\r\nCache-Control: no-store\r\n"
                    + "Connection: close\r\n\r\n\(words)"
                connection.send(
                    content: Data(answer.utf8), contentContext: .finalMessage,
                    completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        receive(Data())
    }
}
