import Foundation
import Network
import Testing

@testable import PurserKit

@Suite struct SignInTests {
    @Test func theChallengeIsS256OfTheVerifier() throws {
        // RFC 7636, appendix B.
        #expect(
            PKCE.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
                == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let one = try PKCE()
        let other = try PKCE()
        #expect(one.verifier.count == 43 && one.challenge.count == 43)
        #expect(one.verifier != other.verifier && one.state != other.state)
    }

    @Test func theBrowsersAddressCarriesTheWholeRequest() throws {
        let link = try ConnectLink(parsing: "https://purser.example.com:8443")
        let metadata = ServerMetadata(
            authorize: "/oauth/authorize", token: "/t", revoke: "/r", version: "")
        let pkce = try PKCE()
        let url = try ServerConnection(link).authorizeURL(
            metadata, pkce: pkce, redirectURI: "http://127.0.0.1:4711/callback",
            deviceName: "Desk & 7 + é")
        #expect(url.absoluteString.hasPrefix("https://purser.example.com:8443/oauth/authorize?"))
        #expect(!url.absoluteString.contains(pkce.verifier))
        let items = try #require(
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(
            Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value) }) == [
                "response_type": "code", "client_id": "purser-mac",
                "redirect_uri": "http://127.0.0.1:4711/callback", "state": pkce.state,
                "code_challenge": pkce.challenge, "code_challenge_method": "S256",
                "device_name": "Desk & 7 + é",
            ])
    }

    private static let issuer = "https%3A%2F%2Fpurser.example.com%3A8443"

    private func read(_ line: String) throws -> SignInCallback {
        try SignInCallback(
            requestLine: line, state: "s1",
            issuer: ServerAddress("https://purser.example.com:8443"))
    }

    @Test func theCallbackGivesTheCodeOrTheRefusal() throws {
        #expect(
            try read("GET /callback?code=abc&state=s1&iss=\(Self.issuer) HTTP/1.1") == .code("abc"))
        #expect(
            try read("GET /callback?error=access_denied&state=s1&iss=\(Self.issuer) HTTP/1.1")
                == .refused)
    }

    @Test(arguments: [
        "GET /callback?code=abc&state=forged&iss=\(issuer) HTTP/1.1",
        "GET /callback?code=abc&iss=\(issuer) HTTP/1.1",
        "GET /callback?code=abc&state=s1&state=s1&iss=\(issuer) HTTP/1.1",
        "GET /callback?code=abc&state=s1&iss=https://evil.example.com HTTP/1.1",
        "GET /callback?code=abc&state=s1 HTTP/1.1",
        "GET /other?code=abc&state=s1&iss=\(issuer) HTTP/1.1",
        "POST /callback?code=abc&state=s1&iss=\(issuer) HTTP/1.1", "GET", "",
    ])
    func anythingElseIsNotThisSignIn(line: String) {
        #expect(throws: (any Error).self) { try read(line) }
    }

    @Test func theListenerWaitsPastStrayRequests() async throws {
        let issuer = try ServerAddress("https://purser.example.com:8443")
        let listener = try await LoopbackListener(state: "s1", issuer: issuer)
        #expect(listener.redirectURI.hasPrefix("http://127.0.0.1:"))
        async let callback = listener.callback(within: .seconds(10))
        #expect(
            try await visit("\(listener.redirectURI)?code=x&state=no&iss=\(Self.issuer)") == 404)
        #expect(
            try await visit("\(listener.redirectURI)?code=abc&state=s1&iss=\(Self.issuer)") == 200)
        #expect(try await callback == .code("abc"))
    }

    @Test func aCallbackBeforeTheWaitIsKeptAndASecondIsIgnored() async throws {
        let issuer = try ServerAddress("https://purser.example.com:8443")
        let listener = try await LoopbackListener(state: "s1", issuer: issuer)
        for code in ["first", "second"] {
            let back = "\(listener.redirectURI)?code=\(code)&state=s1&iss=\(Self.issuer)"
            #expect(try await visit(back) == 200)
        }
        #expect(try await listener.callback(within: .seconds(5)) == .code("first"))
    }

    /// Sends this much of a request that never ends. Returns how long the listener kept it.
    private func hold(_ listener: LoopbackListener, bytes: Int) async throws -> Duration {
        let port = try #require(URL(string: listener.redirectURI)?.port)
        let connection = NWConnection(
            host: "127.0.0.1", port: try #require(NWEndpoint.Port(rawValue: UInt16(port))),
            using: .tcp)
        defer { connection.cancel() }
        let start = ContinuousClock.now
        connection.start(queue: .global())
        connection.send(content: Data(repeating: 65, count: bytes), completion: .idempotent)
        await withCheckedContinuation { done in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in
                done.resume()
            }
        }
        return ContinuousClock.now - start
    }

    @Test func theListenerLimitsWhatItReads() async throws {
        let issuer = try ServerAddress("https://purser.example.com:8443")
        let patient = try await LoopbackListener(
            state: "s1", issuer: issuer, patience: .seconds(60))
        #expect(try await hold(patient, bytes: 70_000) < .seconds(30))
        let quick = try await LoopbackListener(
            state: "s1", issuer: issuer, patience: .milliseconds(200))
        let kept = try await hold(quick, bytes: 10)
        #expect(kept > .milliseconds(150) && kept < .seconds(30))
        // Neither ends the wait.
        let back = "\(quick.redirectURI)?code=abc&state=s1&iss=\(Self.issuer)"
        #expect(try await visit(back) == 200)
        #expect(try await quick.callback(within: .seconds(5)) == .code("abc"))
    }

    @Test func aCodeIsBoundToItsRequest() async throws {
        let purser = try await TestPurser()
        let server = ServerConnection(try purser.link())
        let metadata = try await server.discover(appVersion: TestPurser.version)
        let back = "http://127.0.0.1:4711/callback"
        func exchange(redeeming other: PKCE? = nil, at redirect: String) async throws {
            let pkce = try PKCE()
            let code = try purser.authorize(
                try server.authorizeURL(
                    metadata, pkce: pkce, redirectURI: back, deviceName: "desk"))
            _ = try await server.exchange(
                code: code, pkce: other ?? pkce, redirectURI: redirect, at: metadata)
        }
        try await exchange(at: back)
        await #expect(throws: PurserError.signedOut("")) {
            try await exchange(redeeming: PKCE(), at: back)
        }
        await #expect(throws: PurserError.signedOut("")) {
            try await exchange(at: "http://127.0.0.1:4712/callback")
        }
    }

    @Test func theListenerGivesUp() async throws {
        let issuer = try ServerAddress("https://purser.example.com:8443")
        let listener = try await LoopbackListener(state: "s1", issuer: issuer)
        #expect(try await listener.callback(within: .milliseconds(50)) == nil)
        await #expect(throws: (any Error).self) { try await visit(listener.redirectURI) }
    }

    @Test func secretsAreNeverPrinted() throws {
        let pkce = try PKCE()
        let tokens = IssuedTokens(
            accessToken: "access-secret", refreshToken: "purser_rt_secret", expiresIn: 1)
        let credential = Credential(token: "access-secret", generation: 3)
        for value in [pkce, tokens, credential] as [Any] {
            var dumped = ""
            dump(value, to: &dumped)
            for text in ["\(value)", String(reflecting: value), dumped, "\([value])"] {
                #expect(!text.contains("secret") && !text.contains(pkce.verifier))
            }
        }
    }
}

/// What the browser does: one plain GET on the loopback address.
@discardableResult
func visit(_ address: String) async throws -> Int {
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let (_, response) = try await session.data(from: try #require(URL(string: address)))
    return try #require(response as? HTTPURLResponse).statusCode
}
