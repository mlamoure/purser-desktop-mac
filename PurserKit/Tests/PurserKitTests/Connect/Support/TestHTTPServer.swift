import Foundation
import Network
import Security
import Synchronization

/// An HTTPS server in this process, on a loopback port of its own. It presents the certificates it
/// is given and answers one request per connection.
final class TestHTTPServer: Sendable {
    struct Request: Sendable {
        let method: String
        /// The path and query as sent.
        let target: String
        /// By lowercased name.
        let headers: [String: String]
        let body: Data

        var path: String { String(target.prefix { $0 != "?" }) }

        /// A form body's fields.
        var form: [String: String] {
            var parts = URLComponents()
            parts.percentEncodedQuery = String(decoding: body, as: UTF8.self)
                .replacing("+", with: "%20")
            return Dictionary(
                (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 }
            )
        }
    }

    struct Answer: Sendable {
        var status = 200
        var headers: [String: String] = ["Content-Type": "application/json"]
        var body = Data()
        /// Sends the body one byte at a time, this far apart.
        var trickle: Duration?

        static func json(_ text: String, status: Int = 200) -> Answer {
            Answer(status: status, body: Data(text.utf8))
        }
    }

    typealias Handler = @Sendable (Request) async -> Answer

    final class Count: Sendable {
        private let value = Mutex(0)
        var now: Int { value.withLock { $0 } }
        func add() { value.withLock { $0 += 1 } }
    }

    let port: UInt16
    /// How often anyone connected, whether or not they said anything.
    let connections = Count()
    private let listener: NWListener

    /// `identity` nil serves plain HTTP. `version` is the only TLS version it speaks.
    init(
        identity: SecIdentity?, chain: [SecCertificate] = [],
        speaks version: tls_protocol_version_t = .TLSv13,
        handler: @escaping Handler
    ) async throws {
        let parameters: NWParameters
        if let identity {
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_min_tls_protocol_version(
                tls.securityProtocolOptions, version)
            sec_protocol_options_set_max_tls_protocol_version(
                tls.securityProtocolOptions, version)
            sec_protocol_options_set_local_identity(
                tls.securityProtocolOptions,
                sec_identity_create_with_certificates(identity, chain as CFArray)!)
            parameters = NWParameters(tls: tls)
        } else {
            parameters = .tcp
        }
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [connections] connection in
            connections.add()
            connection.start(queue: .global())
            Task { await Self.serve(connection, handler) }
        }
        let started = Mutex(false)
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            listener.stateUpdateHandler = { state in
                let result: Result<Void, any Error>
                switch state {
                case .ready: result = .success(())
                case .failed(let error): result = .failure(error)
                default: return
                }
                let first = started.withLock { started in
                    defer { started = true }
                    return !started
                }
                if first { done.resume(with: result) }
            }
            listener.start(queue: .global())
        }
        self.listener = listener
        port = listener.port!.rawValue
    }

    deinit { listener.cancel() }

    func stop() { listener.cancel() }

    private static func serve(_ connection: NWConnection, _ handler: Handler) async {
        defer { connection.cancel() }
        guard let request = try? await read(connection) else { return }
        let answer = await handler(request)
        var head = "HTTP/1.1 \(answer.status) Answer\r\nContent-Length: \(answer.body.count)\r\n"
        for (name, value) in answer.headers { head += "\(name): \(value)\r\n" }
        head += "Connection: close\r\n\r\n"
        if let pause = answer.trickle {
            connection.send(content: Data(head.utf8), completion: .idempotent)
            for byte in answer.body {
                try? await Task.sleep(for: pause)
                connection.send(content: Data([byte]), completion: .idempotent)
            }
        }
        await withCheckedContinuation { done in
            connection.send(
                content: answer.trickle == nil ? Data(head.utf8) + answer.body : nil,
                contentContext: .finalMessage,
                completion: .contentProcessed { _ in done.resume() })
        }
    }

    private static func read(_ connection: NWConnection) async throws -> Request? {
        var received = Data()
        while true {
            if let end = received.range(of: Data("\r\n\r\n".utf8)) {
                let lines = String(decoding: received[..<end.lowerBound], as: UTF8.self)
                    .components(separatedBy: "\r\n")
                let first = lines[0].split(separator: " ").map(String.init)
                guard first.count == 3 else { return nil }
                var headers: [String: String] = [:]
                for line in lines.dropFirst() {
                    let parts = line.split(separator: ":", maxSplits: 1)
                    guard parts.count == 2 else { continue }
                    headers[parts[0].lowercased()] = parts[1].trimmingCharacters(in: .whitespaces)
                }
                let body = received[end.upperBound...]
                if body.count >= Int(headers["content-length"] ?? "0")! {
                    return Request(
                        method: first[0], target: first[1], headers: headers, body: Data(body))
                }
            }
            let more = try await withCheckedThrowingContinuation {
                (done: CheckedContinuation<Data?, any Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) {
                    data, _, _, error in
                    if let error {
                        done.resume(throwing: error)
                    } else {
                        done.resume(returning: data)
                    }
                }
            }
            guard let more else { return nil }
            received += more
        }
    }
}
