import CryptoKit
import Foundation
import Network
import Security
import Synchronization
import Testing

@testable import PurserKit

/// A stand-in for a Purser server on one TLS port, as the real one is: `/live`, the token endpoint
/// and plain REST reads. The test plays the server on each socket. Every token is made up.
final class LiveServer: Sendable {
    struct State {
        var serial = 0
        var refreshes = 0
        /// The next refreshes are refused: the person signed this device out.
        var isSignedOut = false
        /// Answers `/live` with this status line instead of opening it.
        var refusal: String?
        /// The targets of all plain reads.
        var reads: [String] = []
        /// The targets of the sockets, and whether one came with a token in a header.
        var upgrades: [String] = []
        var headerTokens = 0
        var sockets: [LiveServerSocket] = []
    }

    final class SharedState: Sendable {
        private let value = Mutex(State())
        func with<T: Sendable>(_ work: @Sendable (inout State) -> T) -> T {
            value.withLock { work(&$0) }
        }
    }

    let state = SharedState()
    private let authority = TestAuthority()
    private let listener: NWListener

    init() async throws {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(
            tls.securityProtocolOptions,
            sec_identity_create_with_certificates(
                authority.identity(for: ["localhost"]), [authority.certificate] as CFArray)!)
        let parameters = NWParameters(tls: tls)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [state] connection in
            connection.start(queue: .global())
            Task { try? await Self.serve(connection, state) }
        }
        let states = AsyncStream<NWListener.State> { [listener] states in
            listener.stateUpdateHandler = { states.yield($0) }
            listener.start(queue: .global())
        }
        for await state in states {
            if case .ready = state { break }
            if case .failed(let error) = state { throw error }
        }
    }

    deinit { listener.cancel() }

    /// A sign-in on this server.
    func grant(pings: ServerSocket.Pings = .init()) throws -> Grant {
        let port = try #require(listener.port?.rawValue)
        let link = ConnectLink(
            server: try ServerAddress("https://localhost:\(port)"),
            trust: .pinned(Fingerprint(of: authority.der)))
        return Grant(
            server: ServerConnection(link, pings: pings),
            metadata: ServerMetadata(
                authorize: "/oauth/authorize", token: "/oauth/token", revoke: "/oauth/revoke",
                version: "2027.1.0"),
            store: MemoryStore(), refreshToken: "made-up-refresh-0")
    }

    /// Waits for socket number `count`, checks its first frame, and lets it in.
    func open(
        _ count: Int, token: String, _ location: SourceLocation = #_sourceLocation
    ) async throws -> LiveServerSocket {
        await eventually("socket \(count) signs in", location) {
            state.with { $0.sockets.count >= count && !$0.sockets[count - 1].received.isEmpty }
        }
        let socket = try #require(
            state.with { $0.sockets.dropFirst(count - 1).first }, sourceLocation: location)
        #expect(
            socket.received.first == ["type": "auth", "token": .string(token)],
            sourceLocation: location)
        socket.send(#"{"type":"ready","protocol":1,"max_subscriptions":200,"expires_at":null}"#)
        return socket
    }

    private static func serve(_ connection: NWConnection, _ state: SharedState) async throws {
        var received = Data()
        var end: Range<Data.Index>?
        while end == nil {
            received += try await connection.more()
            end = received.range(of: Data("\r\n\r\n".utf8))
        }
        let lines = String(decoding: received[..<end!.lowerBound], as: UTF8.self)
            .components(separatedBy: "\r\n")
        let target = String(lines[0].split(separator: " ")[1])
        func header(_ name: String) -> String? {
            lines.first { $0.lowercased().hasPrefix("\(name):") }.map {
                $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces)
            }
        }

        if target.hasPrefix("/live") {
            let hasToken = header("authorization") != nil
            let refusal = state.with { state in
                state.upgrades.append(target)
                if hasToken { state.headerTokens += 1 }
                return state.refusal
            }
            if let refusal {
                connection.finish(refusal, #"{"detail":"no upgrade"}"#)
                return
            }
            // RFC 6455: the key and this constant, hashed with SHA-1.
            let key = (header("sec-websocket-key") ?? "") + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
            let accept = Data(Insecure.SHA1.hash(data: Data(key.utf8))).base64EncodedString()
            let head =
                "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n"
                + "Connection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n"
            connection.send(content: Data(head.utf8), completion: .idempotent)
            let socket = LiveServerSocket(connection)
            state.with { $0.sockets.append(socket) }
            await socket.receive(after: Data(received[end!.upperBound...]))
            return
        }
        if target == "/oauth/token" {
            let answer = state.with { state in
                state.refreshes += 1
                if state.isSignedOut { return #"{"error":"invalid_grant"}"# }
                state.serial += 1
                return """
                    {"access_token":"made-up-access-\(state.serial)","token_type":"Bearer",\
                    "expires_in":900,"refresh_token":"made-up-refresh-\(state.serial)"}
                    """
            }
            let isRefused = answer.contains("invalid_grant")
            connection.finish(isRefused ? "HTTP/1.1 400 Bad Request" : "HTTP/1.1 200 OK", answer)
            return
        }
        state.with { $0.reads.append(target) }
        connection.finish("HTTP/1.1 200 OK", #"{"n":"rest"}"#)
    }
}

/// The server's end of one socket.
final class LiveServerSocket: Sendable {
    private let connection: NWConnection
    private let frames = Mutex<[JSONValue]>([])
    private let ended = Mutex(false)
    private let silent = Mutex(false)
    private let pinged = Mutex(0)

    fileprivate init(_ connection: NWConnection) { self.connection = connection }

    /// Every frame from the app.
    var received: [JSONValue] { frames.withLock { $0 } }
    /// The app closed it, or its connection ended.
    var isOver: Bool { ended.withLock { $0 } }

    /// How many pings of the app it answered.
    var pings: Int { pinged.withLock { $0 } }

    func received(_ type: JSONValue) -> [JSONValue] { received.filter { $0["type"] == type } }

    func send(_ text: String) { send(opcode: 1, Data(text.utf8)) }

    func close(_ code: UInt16) { send(opcode: 8, Data([UInt8(code >> 8), UInt8(code & 0xFF)])) }

    /// The server is gone, and nothing told the connection: no frame is read or answered any more.
    func fallSilent() { silent.withLock { $0 = true } }

    /// The connection breaks, without a word.
    func cut() { connection.forceCancel() }

    private func send(opcode: UInt8, _ body: Data) {
        var frame = Data([0x80 | opcode])
        switch body.count {
        case ..<126: frame.append(UInt8(body.count))
        case ..<65_536: frame += [126, UInt8(body.count >> 8), UInt8(body.count & 0xFF)]
        default:
            frame.append(127)
            frame += (0..<8).reversed().map { UInt8(truncatingIfNeeded: body.count >> ($0 * 8)) }
        }
        connection.send(content: frame + body, completion: .idempotent)
    }

    /// Reads the app's frames until it is gone. The app sends short ones, each in one piece.
    fileprivate func receive(after rest: Data) async {
        var bytes = [UInt8](rest)
        defer { ended.withLock { $0 = true } }
        while true {
            while let (opcode, body, length) = Self.frame(in: bytes) {
                bytes.removeFirst(length)
                if silent.withLock({ $0 }) { continue }
                if opcode == 9 {
                    pinged.withLock { $0 += 1 }
                    send(opcode: 10, body)
                }
                if opcode == 8 {
                    send(opcode: 8, body)
                    return
                }
                if opcode == 1, let frame = try? Coding.decoder.decode(JSONValue.self, from: body) {
                    frames.withLock { $0.append(frame) }
                }
            }
            guard let more = try? await connection.more() else { return }
            bytes += more
        }
    }

    private static func frame(in bytes: [UInt8]) -> (opcode: UInt8, body: Data, length: Int)? {
        guard bytes.count >= 2 else { return nil }
        var count = Int(bytes[1] & 0x7F)
        var start = 2
        if count == 126 {
            guard bytes.count >= 4 else { return nil }
            count = Int(bytes[2]) << 8 | Int(bytes[3])
            start = 4
        }
        guard bytes.count >= start + 4 + count else { return nil }
        let mask = bytes[start..<start + 4]
        let body = bytes[(start + 4)..<(start + 4 + count)].enumerated().map { place, byte in
            byte ^ mask[mask.startIndex + place % 4]
        }
        return (bytes[0] & 0x0F, Data(body), start + 4 + count)
    }
}

extension NWConnection {
    fileprivate func more() async throws -> Data {
        try await withCheckedThrowingContinuation { done in
            receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, error in
                if let data {
                    done.resume(returning: data)
                } else {
                    done.resume(throwing: error ?? NWError.posix(.ECONNRESET))
                }
            }
        }
    }

    fileprivate func finish(_ status: String, _ body: String) {
        let head =
            "\(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n"
            + "Connection: close\r\n\r\n"
        send(
            content: Data((head + body).utf8), contentContext: .finalMessage,
            completion: .contentProcessed { [self] _ in cancel() })
    }
}
