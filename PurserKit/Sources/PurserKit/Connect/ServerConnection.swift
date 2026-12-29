import Foundation
import Network
import os

/// The HTTPS connection to one server, under one trust. Requests and the live socket both use it.
final class ServerConnection: Sendable {
    let link: ConnectLink
    private let session: URLSession
    private let evaluator: TrustEvaluator
    private let pings: ServerSocket.Pings

    init(_ link: ConnectLink, pings: ServerSocket.Pings = .init()) {
        self.link = link
        self.pings = pings
        let settings = URLSessionConfiguration.ephemeral
        // So every connection has forward secrecy, which TLS 1.2 leaves to the cipher suite.
        settings.tlsMinimumSupportedProtocolVersion = .TLSv13
        settings.timeoutIntervalForRequest = 60
        settings.requestCachePolicy = .reloadIgnoringLocalCacheData
        settings.urlCache = nil
        settings.httpCookieStorage = nil
        settings.urlCredentialStorage = nil
        settings.httpAdditionalHeaders = [
            "User-Agent": "purser-desktop-mac/\(AppVersion.current)"
        ]
        evaluator = TrustEvaluator(server: link.server, trust: link.trust)
        session = URLSession(configuration: settings, delegate: evaluator, delegateQueue: nil)
    }

    /// The session keeps its delegate alive until it is told to end.
    deinit { session.finishTasksAndInvalidate() }

    /// Sends one request and returns the answer, whatever its status. `timeout` is for all of it,
    /// however steadily the server sends.
    func send(
        _ request: APIRequest, token: String? = nil, timeout: TimeInterval? = nil
    ) async throws -> APIAnswer {
        try await reply(to: request, token: token, timeout: timeout).answer
    }

    /// The same, with the answer's headers: only setting up a server and a one-time code need them.
    func reply(
        to request: APIRequest, token: String? = nil, timeout: TimeInterval? = nil
    ) async throws -> (answer: APIAnswer, headers: HTTPURLResponse) {
        var message = URLRequest(url: try link.server.url(request.target))
        message.httpMethod = request.method
        if let body = try request.encodedBody() {
            message.httpBody = body.data
            message.setValue(body.contentType, forHTTPHeaderField: "Content-Type")
        }
        // The server says nothing while it reads an uploaded file.
        if case .data = request.body { message.timeoutInterval = 900 }
        // Nor while it waits for the banks, one after another.
        if request.method == "POST", request.path.hasPrefix("/connections"),
            request.path.hasSuffix("/sync")
        {
            message.timeoutInterval = 900
        }
        // Nor while it asks the AI about one transaction after another.
        if request.path == "/categorize/ask" { message.timeoutInterval = 900 }
        if let timeout { message.timeoutInterval = timeout }
        if let token { message.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (body, response) = try await answer(to: message, within: timeout)
        guard let response = response as? HTTPURLResponse else {
            throw PurserError.unreadable("not an HTTP answer")
        }
        let answer = APIAnswer(
            status: response.statusCode, etag: response.value(forHTTPHeaderField: "ETag"),
            body: body, contentType: response.value(forHTTPHeaderField: "Content-Type"),
            retryAfter: response.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) })
        return (answer, response)
    }

    func webSocket(path: String) throws -> ServerSocket {
        ServerSocket(
            session.webSocketTask(with: try link.server.url(path, scheme: "wss")), pings: pings)
    }

    private func answer(
        to message: URLRequest, within limit: TimeInterval?
    ) async throws -> (Data, URLResponse) {
        do {
            guard let limit else { return try await session.data(for: message) }
            return try await withThrowingTaskGroup(of: (Data, URLResponse).self) { group in
                group.addTask { try await self.session.data(for: message) }
                group.addTask {
                    try await Task.sleep(for: .seconds(limit))
                    throw URLError(.timedOut)
                }
                defer { group.cancelAll() }
                guard let first = try await group.next() else { throw URLError(.timedOut) }
                return first
            }
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw await explain(error)
        }
    }

    private func explain(_ error: any Error) async -> PurserError {
        let code = (error as? URLError)?.code
        if code == .cancelled, let refusal = evaluator.refusal {
            Log.connect.error("The server's certificate was refused.")
            return refusal
        }
        let mayBeKeptOff: [URLError.Code?] = [
            .notConnectedToInternet, .cannotConnectToHost, .timedOut,
        ]
        if mayBeKeptOff.contains(code), await isKeptOffLocalNetwork() { return .localNetworkDenied }
        if code == .secureConnectionFailed, Self.isTooOld(error) {
            return .unreachable(Words.tooOldTLS)
        }
        return code == .timedOut
            ? .unreachable("it took too long to answer")
            : .unreachable(Self.reason(error))
    }

    /// The system's sentence, as a part of one of ours: without its full stop.
    static func reason(_ error: any Error) -> String {
        let words = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.hasSuffix(".") ? String(words.dropLast()) : words
    }

    /// The server ended the handshake over the version: "peer protocol version", or its alert.
    private static func isTooOld(_ error: any Error) -> Bool {
        let status = (error as NSError).userInfo["_kCFStreamErrorCodeKey"] as? Int
        return status == Int(errSSLPeerProtocolVersion)
    }

    /// URLSession reports a refused local network as "not connected". The path of a plain
    /// connection to the same place says which it was. Nothing is sent on it.
    private func isKeptOffLocalNetwork() async -> Bool {
        let host = NWEndpoint.Host(link.server.host.trimmingCharacters(in: ["[", "]"]))
        let probe = NWConnection(
            host: host, port: NWEndpoint.Port(rawValue: UInt16(link.server.port)) ?? .https,
            using: .tcp)
        defer { probe.cancel() }
        let states = AsyncStream<NWConnection.State> { states in
            probe.stateUpdateHandler = { states.yield($0) }
            probe.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { states.finish() }
        }
        for await state in states {
            switch state {
            case .setup, .preparing: continue
            default: return probe.currentPath?.unsatisfiedReason == .localNetworkDenied
            }
        }
        return false
    }
}

/// One live socket to the server, open from the start. The task inside is not handed out: a delegate
/// set on it would take the place of the one that checks certificates and follows no redirect.
public final class ServerSocket: Sendable {
    /// How often the server is asked for a sign of life, and how long it may take to give one. A
    /// server that lost its power, or a router that forgot the connection, closes nothing.
    struct Pings {
        var interval = Duration.seconds(30)
        var limit = Duration.seconds(10)
    }

    private let task: URLSessionWebSocketTask
    private let pinging: Task<Void, Never>

    fileprivate init(_ task: URLSessionWebSocketTask, pings: Pings) {
        self.task = task
        // A page of transactions is larger than the 1 MiB that is standard.
        task.maximumMessageSize = 16 * 1024 * 1024
        task.resume()
        pinging = Task.detached {
            while true {
                try? await Task.sleep(for: pings.interval)
                if Task.isCancelled { return }
                guard await Self.answers(task, within: pings.limit) else {
                    // Whoever waits in `receive` hears of it.
                    if !Task.isCancelled { task.cancel() }
                    return
                }
            }
        }
    }

    deinit {
        pinging.cancel()
        task.cancel()
    }

    private static func answers(
        _ task: URLSessionWebSocketTask, within limit: Duration
    ) async -> Bool {
        let (answers, answer) = AsyncStream.makeStream(of: Bool.self)
        task.sendPing { error in
            answer.yield(error == nil)
            answer.finish()
        }
        let timer = Task {
            try? await Task.sleep(for: limit)
            answer.finish()
        }
        defer { timer.cancel() }
        return await answers.first { _ in true } ?? false
    }

    public func send(_ text: String) async throws { try await task.send(.string(text)) }

    /// The next message. Throws once the socket is closed; `closeCode` then says how.
    public func receive() async throws -> String {
        switch try await task.receive() {
        case .string(let text): text
        case .data(let data): String(decoding: data, as: UTF8.self)
        @unknown default: throw PurserError.unreadable("a message on the live socket")
        }
    }

    public func close() {
        pinging.cancel()
        task.cancel(with: .normalClosure, reason: nil)
    }

    /// What the server closed the socket with, 4401 for example. Nil while it is open, or when it
    /// ended without a word.
    public var closeCode: Int? {
        task.closeCode == .invalid ? nil : task.closeCode.rawValue
    }

    /// The HTTP status of the answer to opening it: 101 when it opened. Nil before there is one.
    public var status: Int? { (task.response as? HTTPURLResponse)?.statusCode }
}

/// What this part of the app logs: which step failed, never an address, a token or an answer.
enum Log {
    static let connect = Logger(subsystem: "io.github.mlamoure.Purser", category: "connect")

    /// `what` was meant to happen to the stored sign-in. Only the status is logged.
    static func keychain(_ what: StaticString, _ error: any Error) {
        let status = (error as? KeychainFailure)?.status ?? 0
        connect.error(
            "The sign-in could not be \(what, privacy: .public) in the Keychain (\(status)).")
    }
}
