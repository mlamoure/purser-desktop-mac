import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import PurserKit

/// A stand-in for a Purser server, with its own certificate authority: discovery, the token
/// endpoint with the server's rule that a spent refresh token ends the sign-in, revocation, and
/// one read. Every token is made up.
final class TestPurser: Sendable {
    struct State {
        /// One per sign-in, so revoking an old one leaves the current one alone.
        var family = 0
        var refreshToken = ""
        var accessToken: String?
        var isRevoked = false
        var serial = 0
        var expiresIn = 900
        /// How long the next token lives, in place of `expiresIn`.
        var nextExpiresIn: Int?
        /// Every read is refused, whatever its token.
        var refusesReads = false
        /// Every refresh token that was presented, in order.
        var presented: [String] = []
        var wasReused = false
        var revocations = 0
        var reads = 0
        var discovery: [String: String?] = [:]
        /// The next refreshes fail with a 503.
        var isUnavailable = false
        var redirect: String?
        /// The next exchange is done at once, and answered when this opens.
        var exchangeGate: Gate?
        /// Refreshes are not answered before this opens.
        var gate: Gate?
        /// What the sign-in page was asked for, by the code it gave out.
        var authorized: [String: Authorization] = [:]
        var exchanges = 0
        /// Answers what the stand-in itself does not know. `isSignedIn` is whether the request has
        /// the app's current access token.
        var others:
            (
                @Sendable (_ request: TestHTTPServer.Request, _ isSignedIn: Bool) -> TestHTTPServer
                    .Answer?
            )?
    }

    /// Closed until a test opens it, however long that takes.
    final class Gate: Sendable {
        private let (stream, opening) = AsyncStream<Never>.makeStream()
        func open() { opening.finish() }
        func wait() async { for await _ in stream {} }
    }

    struct Authorization {
        let challenge: String
        let redirectURI: String
    }

    static let version = "2027.1.0"

    let authority: TestAuthority
    let state: SharedState
    private let server: TestHTTPServer

    final class SharedState: Sendable {
        private let value = Mutex(State())
        func with<T: Sendable>(_ work: @Sendable (inout State) -> T) -> T {
            value.withLock { work(&$0) }
        }
    }

    init(
        authority: TestAuthority = TestAuthority(), hosts: [String] = ["localhost", "127.0.0.1"],
        valid: ClosedRange<TimeInterval> = -86_400...90 * 86_400, sendsAuthority: Bool = true
    ) async throws {
        self.authority = authority
        let state = SharedState()
        self.state = state
        server = try await TestHTTPServer(
            identity: authority.identity(for: hosts, valid: valid),
            chain: sendsAuthority ? [authority.certificate] : []
        ) { await Self.answer($0, state) }
    }

    var port: UInt16 { server.port }
    var address: String { "https://localhost:\(port)" }
    var pinnedLink: String { "purser://connect?url=\(address)&fp=sha256:\(authority.fingerprint)" }
    func link() throws -> ConnectLink { try ConnectLink(parsing: pinnedLink) }
    func stop() { server.stop() }

    /// What the sign-in page does when the person allows this device. Returns the code.
    func authorize(_ address: URL) throws -> String {
        let items = URLComponents(url: address, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        try #require(value("code_challenge_method") == "S256")
        let asked = Authorization(
            challenge: try #require(value("code_challenge")),
            redirectURI: try #require(value("redirect_uri")))
        return state.with { state in
            let code = "good-code-\(state.serial)-\(state.authorized.count)"
            state.authorized[code] = asked
            return code
        }
    }

    var refreshes: Int { state.with { $0.presented.count } }

    /// No refresh token was sent twice.
    func expectNoReuse(_ location: SourceLocation = #_sourceLocation) {
        let (presented, reused) = state.with { ($0.presented, $0.wasReused) }
        #expect(!reused, sourceLocation: location)
        #expect(Set(presented).count == presented.count, sourceLocation: location)
    }

    private static func issue(_ state: inout State) -> TestHTTPServer.Answer {
        state.serial += 1
        state.refreshToken = "purser_rt_\(state.family).secret-\(state.serial)"
        state.accessToken = "access-secret-\(state.serial)"
        defer { state.nextExpiresIn = nil }
        return .json(
            """
            {"access_token":"access-secret-\(state.serial)","token_type":"Bearer",\
            "expires_in":\(state.nextExpiresIn ?? state.expiresIn),"refresh_token":"\(state.refreshToken)",\
            "scope":"read write"}
            """)
    }

    private static func answer(
        _ request: TestHTTPServer.Request, _ state: SharedState
    ) async -> TestHTTPServer.Answer {
        let (others, isSignedIn) = state.with { state in
            (
                state.others,
                state.accessToken.map { request.headers["authorization"] == "Bearer \($0)" }
                    ?? false
            )
        }
        if let answer = others?(request, isSignedIn) { return answer }
        // The refused token comes back in the answer, as a careless proxy might do.
        let form = request.form
        let invalid = TestHTTPServer.Answer.json(
            """
            {"error":"invalid_grant","error_description":"no: \(form["refresh_token"] ?? "")"}
            """, status: 400)
        let origin = "https://\(request.headers["host"] ?? "")"
        switch (request.method, request.path) {
        case ("GET", "/.well-known/oauth-authorization-server"):
            var fields: [String: String?] = [
                "issuer": origin, "authorization_endpoint": "\(origin)/oauth/authorize",
                "token_endpoint": "\(origin)/oauth/token",
                "revocation_endpoint": "\(origin)/oauth/revoke",
                "purser_version": version, "purser_oldest_client_version": "2026.12.9",
                "code_challenge_methods_supported": "S256",
            ]
            fields.merge(state.with { $0.discovery }) { $1 }
            let members = fields.compactMap { name, value in
                value.map { value in
                    name.hasSuffix("_supported")
                        ? "\"\(name)\":[\"\(value)\"]" : "\"\(name)\":\"\(value)\""
                }
            }
            return .json("{\(members.joined(separator: ","))}")
        case ("POST", "/oauth/token"):
            guard form["client_id"] == "purser-mac" else {
                return .json(#"{"error":"invalid_client"}"#, status: 401)
            }
            if form["grant_type"] == "authorization_code" {
                let hash = SHA256.hash(data: Data((form["code_verifier"] ?? "").utf8))
                let challenge = Data(hash).base64EncodedString()
                    .replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
                let (answer, gate) = state.with { state in
                    state.exchanges += 1
                    defer { state.exchangeGate = nil }
                    // A code works once, for the page and the address it was asked with.
                    guard let asked = state.authorized.removeValue(forKey: form["code"] ?? ""),
                        asked.challenge == challenge, asked.redirectURI == form["redirect_uri"]
                    else { return (invalid, state.exchangeGate) }
                    state.isRevoked = false
                    state.family += 1
                    return (issue(&state), state.exchangeGate)
                }
                await gate?.wait()
                return answer
            }
            let presented = form["refresh_token"] ?? ""
            state.with { $0.presented.append(presented) }
            // Slow, so that a client that races itself is caught.
            if let gate = state.with({ $0.gate }) {
                await gate.wait()
            } else {
                try? await Task.sleep(for: .milliseconds(80))
            }
            return state.with { state in
                if state.isUnavailable { return .json(#"{"detail":"busy"}"#, status: 503) }
                if state.isRevoked { return invalid }
                if presented == state.refreshToken { return issue(&state) }
                state.wasReused = true
                state.isRevoked = true
                state.accessToken = nil
                return invalid
            }
        case ("POST", "/oauth/revoke"):
            state.with { state in
                state.revocations += 1
                let family = "purser_rt_\(state.family)."
                guard form["token"]?.hasPrefix(family) == true else { return }
                state.isRevoked = true
                state.accessToken = nil
            }
            return .json("{}")
        case ("GET", "/accounts"):
            return state.with { state in
                if let redirect = state.redirect {
                    return TestHTTPServer.Answer(status: 307, headers: ["Location": redirect])
                }
                guard let token = state.accessToken, !state.isRevoked, !state.refusesReads,
                    request.headers["authorization"] == "Bearer \(token)"
                else { return .json(#"{"detail":"Not authenticated"}"#, status: 401) }
                state.reads += 1
                return .json("[]")
            }
        default:
            return .json(#"{"detail":"Not Found"}"#, status: 404)
        }
    }
}

/// Waits for something that happens soon, and fails when it does not.
@MainActor func eventually(
    _ what: Comment, _ location: SourceLocation = #_sourceLocation,
    _ condition: @MainActor () async throws -> Bool
) async rethrows {
    // Long, because the Mac may be busy; it costs time only when something is wrong.
    let end = ContinuousClock.now + .seconds(30)
    repeat {
        if try await condition() { return }
        try? await Task.sleep(for: .milliseconds(10))
    } while ContinuousClock.now < end
    Issue.record(what, sourceLocation: location)
}
