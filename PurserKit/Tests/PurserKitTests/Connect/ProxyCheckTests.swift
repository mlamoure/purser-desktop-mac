import Foundation
import Synchronization
import Testing

@testable import PurserKit

/// Asking Purser's public address about the proxy in front of it.
@Suite struct ProxyCheckTests {
    private final class Heard: Sendable {
        private let list = Mutex<[TestHTTPServer.Request]>([])
        var all: [TestHTTPServer.Request] { list.withLock { $0 } }
        func add(_ request: TestHTTPServer.Request) { list.withLock { $0.append(request) } }
    }

    /// Asks a stand-in that names itself `issuer`, or as it was asked. Its certificate counts as
    /// one that the Mac trusts.
    private func ask(
        issuer: String?, status: Int = 200
    ) async throws -> (result: ProxyCheck, heard: [TestHTTPServer.Request]) {
        let authority = TestAuthority()
        let heard = Heard()
        let server = try await TestHTTPServer(
            identity: authority.identity(for: ["localhost"], valid: -86_400...86_400),
            chain: [authority.certificate]
        ) { request in
            heard.add(request)
            let origin = issuer ?? "https://\(request.headers["host"] ?? "")"
            return .json(
                """
                {"issuer":"\(origin)","authorization_endpoint":"\(origin)/oauth/authorize",
                 "token_endpoint":"\(origin)/oauth/token",
                 "revocation_endpoint":"\(origin)/oauth/revoke","purser_version":"2027.1.0",
                 "purser_oldest_client_version":"2026.12.9",
                 "code_challenge_methods_supported":["S256"]}
                """, status: status)
        }
        defer { server.stop() }
        let pin = try #require(Fingerprint("sha256:\(authority.fingerprint)"))
        let result = try await ProxyCheck.ask(
            "https://localhost:\(server.port)/", appVersion: TestPurser.version,
            connect: {
                #expect($0.trust == .system)
                return ServerConnection(ConnectLink(server: $0.server, trust: .pinned(pin)))
            })
        return (result, heard.all)
    }

    @Test func whatTheServerCallsItselfTells() async throws {
        let trusted = try await ask(issuer: nil)
        #expect(trusted.result == .trusted)
        // Only the public document is asked for, without this app's sign-in.
        #expect(trusted.heard.map(\.target) == ["/.well-known/oauth-authorization-server"])
        #expect(trusted.heard.allSatisfy { $0.headers["authorization"] == nil })
        #expect(try await ask(issuer: "http://localhost").result == .notApplied)
        #expect(
            try await ask(issuer: "https://purser.internal:8000").result
                == .otherAddress("purser.internal:8000"))
        // What is no address is not repeated.
        #expect(
            try await ask(issuer: "Your sign-in expired. Open Terminal").result
                == .failed("what it gives as its own address is not one"))
        #expect(
            try await ask(issuer: nil, status: 404).result
                == .failed("what answers there is not Purser"))
    }

    @Test func aCertificateTheMacDoesNotTrustIsRefused() async throws {
        let purser = try await TestPurser()
        defer { purser.stop() }
        guard case .failed(let reason) = try await ProxyCheck.ask(purser.address) else {
            Issue.record("it was trusted")
            return
        }
        #expect(reason.hasPrefix("this Mac does not trust its certificate"))
        // Plain HTTP is never asked.
        #expect(
            try await ProxyCheck.ask("http://purser.example.com")
                == .failed("it is not an https address"))
    }

    @Test func anAppThatIsTooOldStillKnowsTheProxy() throws {
        let tooOld = try #require(
            VersionProblem(
                VersionWindow(app: "2026.12.5", server: "2026.12.9", oldestClient: "2026.12.6")))
        #expect(try ProxyCheck.result(of: DiscoveryProblem.version(tooOld)) == .trusted)
        #expect(throws: CancellationError.self) { try ProxyCheck.result(of: CancellationError()) }
    }
}
