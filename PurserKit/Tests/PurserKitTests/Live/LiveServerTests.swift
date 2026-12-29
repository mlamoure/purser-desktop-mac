import Foundation
import Testing

@testable import PurserKit

/// The whole way: `Reads` on a real sign-in, over TLS under a pinned authority, against a server in
/// this process. The clock is the real one.
@MainActor @Suite struct LiveServerTests {
    /// A window: what it was handed, by name.
    private final class Page {
        var got: [String] = []
        var watch: Watch?
    }

    private func page(_ reads: Reads, _ request: APIRequest) -> Page {
        let page = Page()
        page.watch = reads.watch(request, as: Named.self) { [weak page] result in
            page?.got.append((try? result.get().n) ?? "failed")
        }
        return page
    }

    private func signedIn(_ server: LiveServer) throws -> Reads {
        let grant = try server.grant()
        return Reads(backend: grant, socket: LiveSocket(grant: grant))
    }

    private func subscribed(
        _ socket: LiveServerSocket, _ location: SourceLocation = #_sourceLocation
    ) async throws -> JSONValue {
        await eventually("subscribes", location) { !socket.received("subscribe").isEmpty }
        return try #require(socket.received("subscribe").first, sourceLocation: location)
    }

    @Test func twoWindowsShareOneSubscriptionAcrossAReconnect() async throws {
        let server = try await LiveServer()
        let reads = try signedIn(server)
        let request = APIRequest.get("/transactions", query: [("q", "a+b"), ("limit", "50")])
        let one = page(reads, request)
        let two = page(reads, request)
        var socket = try await server.open(1, token: "made-up-access-1")
        let frame = try await subscribed(socket)
        #expect(frame["query"] == ["q": "a+b", "limit": "50"])
        await eventually("is on") { reads.status == .on }
        socket.send(answer(frame, "one", etag: "e1"))
        socket.send(answer(frame, "two", etag: "e2", kind: "update"))
        await eventually("both windows") { one.got.last == "two" && two.got.last == "two" }

        socket.close(1012)
        socket = try await server.open(2, token: "made-up-access-1")
        let again = try await subscribed(socket)
        #expect(again["etag"] == "e2" && again["id"] == frame["id"])
        socket.send(#"{"type":"unchanged","id":"\#(frame["id"]!.word)","etag":"e2"}"#)

        // A connection that breaks without a close is found as well.
        socket.cut()
        socket = try await server.open(3, token: "made-up-access-1")
        #expect(try await subscribed(socket)["etag"] == "e2")
        one.watch = nil
        two.watch = nil
        await eventually("lets go") {
            socket.received("unsubscribe") == [["type": "unsubscribe", "id": frame["id"]!]]
        }
        #expect(socket.received("subscribe").count == 1)
        reads.stop()
        await eventually("closes") { socket.isOver }
        // The token is never in an address or a header.
        server.state.with { state in
            #expect(state.upgrades == ["/live", "/live", "/live"] && state.headerTokens == 0)
            #expect(state.reads.isEmpty && state.refreshes == 1)
        }
    }

    /// Nothing closes such a connection: only an unanswered ping tells.
    @Test func aServerThatFallsSilentIsConnectedToAgain() async throws {
        let server = try await LiveServer()
        let pings = ServerSocket.Pings(interval: .milliseconds(50), limit: .milliseconds(1000))
        let grant = try server.grant(pings: pings)
        let reads = Reads(backend: grant, socket: LiveSocket(grant: grant))
        let first = try await server.open(1, token: "made-up-access-1")
        await eventually("is on") { reads.status == .on }
        await eventually("asks again and again") { first.pings >= 3 }
        #expect(server.state.with { $0.sockets.count } == 1 && !first.isOver)
        first.fallSilent()
        _ = try await server.open(2, token: "made-up-access-1")
        await eventually("is on again") { reads.status == .on }
        #expect(server.state.with { $0.reads.isEmpty })
        reads.stop()
    }

    @Test func anAnswerOverOneMegabyteArrives() async throws {
        let server = try await LiveServer()
        let reads = try signedIn(server)
        let page = page(reads, .get("/transactions"))
        let socket = try await server.open(1, token: "made-up-access-1")
        // The server's own limit is 8 MiB.
        let long = String(repeating: "x", count: 8 * 1024 * 1024)
        socket.send(answer(try await subscribed(socket), long, etag: "e1"))
        await eventually("arrives whole") { page.got.first?.count == long.count }
        #expect(reads.status == .on)
        reads.stop()
    }

    @Test func aRefusedTokenIsReplacedOnce() async throws {
        let server = try await LiveServer()
        let reads = try signedIn(server)
        let first = try await server.open(1, token: "made-up-access-1")
        await eventually("is on") { reads.status == .on }
        first.close(4401)
        _ = try await server.open(2, token: "made-up-access-2")
        await eventually("is on again") { reads.status == .on }
        #expect(server.state.with { $0.refreshes } == 2)
        reads.stop()
    }

    @Test func aRefusedRefreshEndsTheSignIn() async throws {
        let server = try await LiveServer()
        let reads = try signedIn(server)
        let socket = try await server.open(1, token: "made-up-access-1")
        await eventually("is on") { reads.status == .on }
        server.state.with { $0.isSignedOut = true }
        socket.close(4401)
        await eventually("is off") { reads.status == .off }
        try? await Task.sleep(for: .milliseconds(1200))
        server.state.with { state in
            #expect(state.refreshes == 2 && state.sockets.count == 1)
        }
    }

    @Test func theServerAskingForATokenGetsItOnTheSameSocket() async throws {
        let server = try await LiveServer()
        let reads = try signedIn(server)
        let socket = try await server.open(1, token: "made-up-access-1")
        await eventually("is on") { reads.status == .on }
        socket.send(#"{"type":"auth_required"}"#)
        await eventually("answers") {
            socket.received("auth").last?["token"] == "made-up-access-2"
        }
        #expect(server.state.with { $0.sockets.count } == 1)
        reads.stop()
    }

    /// An old proxy answers with HTTP/1.0.
    @Test(arguments: ["HTTP/1.1 400 Bad Request", "HTTP/1.0 400 Bad Request", "HTTP/1.1 200 OK"])
    func aRefusedUpgradeFallsBackToREST(status: String) async throws {
        let server = try await LiveServer()
        server.state.with { $0.refusal = status }
        let reads = try signedIn(server)
        let page = page(reads, .get("/transactions", query: [("status", "a"), ("status", "b")]))
        await eventually("says so") { reads.status == .unavailable }
        await eventually("reads over REST") { page.got == ["rest"] }
        #expect(server.state.with { $0.reads } == ["/transactions?status=a&status=b"])
        // It keeps trying, and is back as soon as the proxy lets it through.
        server.state.with { $0.refusal = nil }
        _ = try await server.open(1, token: "made-up-access-1")
        await eventually("is on") { reads.status == .on }
        reads.stop()
    }
}
