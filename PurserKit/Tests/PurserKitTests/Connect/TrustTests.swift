import Foundation
import Network
import Synchronization
import Testing

@testable import PurserKit

@Suite struct TrustTests {
    private func reach(_ link: ConnectLink) async throws -> Int {
        try await ServerConnection(link).send(.get("/anything"), timeout: 10).status
    }

    @Test func thePinnedAuthorityConnects() async throws {
        let purser = try await TestPurser()
        #expect(try await reach(purser.link()) == 404)
    }

    @Test func anIPAddressConnectsToo() async throws {
        let purser = try await TestPurser()
        let link = try ConnectLink(
            parsing: "purser://connect?url=https://127.0.0.1:\(purser.port)"
                + "&fp=sha256:\(purser.authority.fingerprint)")
        #expect(try await reach(link) == 404)
    }

    @Test func anotherAuthorityIsAChangedIdentity() async throws {
        let purser = try await TestPurser()
        let other = Fingerprint(of: TestAuthority("Someone else").der)
        let link = ConnectLink(server: try purser.link().server, trust: .pinned(other))
        await #expect(
            throws: PurserError.identityChanged(
                pinned: other.groups, presented: try purser.link().fingerprintGroups)
        ) { try await reach(link) }
    }

    /// The first connection leaves a TLS session behind, which must not vouch for the second.
    @Test func aGoodPinDoesNotVouchForAnotherOne() async throws {
        let purser = try await TestPurser()
        let good = try purser.link()
        let bad = ConnectLink(
            server: good.server, trust: .pinned(Fingerprint(of: Data("other".utf8))))
        for _ in 0..<3 {
            #expect(try await reach(good) == 404)
            await #expect(throws: PurserError.self) { try await reach(bad) }
        }
    }

    @Test func aServerThatSendsNoAuthorityIsRefused() async throws {
        let purser = try await TestPurser(sendsAuthority: false)
        await #expect(
            throws: PurserError.identityChanged(
                pinned: try #require(try purser.link().fingerprintGroups), presented: nil)
        ) { try await reach(purser.link()) }
    }

    @Test func pinningTheServersOwnCertificateIsNotEnough() async throws {
        let authority = TestAuthority()
        let identity = authority.identity(for: ["localhost"])
        var leaf: SecCertificate?
        SecIdentityCopyCertificate(identity, &leaf)
        let server = try await TestHTTPServer(
            identity: identity, chain: [authority.certificate]
        ) { _ in .json("{}") }
        let pin = Fingerprint(of: SecCertificateCopyData(try #require(leaf)) as Data)
        let link = ConnectLink(
            server: try ServerAddress("https://localhost:\(server.port)"), trust: .pinned(pin))
        await #expect(throws: PurserError.self) { try await reach(link) }
    }

    /// The real authority is public, so anyone can present it beside a certificate of their own.
    @Test func thePinnedAuthorityBesideAForeignCertificateIsRefused() async throws {
        let purser = TestAuthority()
        for name in ["Someone else", "Synthetic Purser authority"] {
            let other = TestAuthority(name)
            for chain in [[purser, other], [other, purser], [purser]] {
                let server = try await TestHTTPServer(
                    identity: other.identity(for: ["localhost"]), chain: chain.map(\.certificate)
                ) { _ in .json("{}") }
                let link = ConnectLink(
                    server: try ServerAddress("https://localhost:\(server.port)"),
                    trust: .pinned(Fingerprint(of: purser.der)))
                await #expect(throws: PurserError.self) { try await reach(link) }
            }
        }
    }

    @Test func theWrongNameIsRefused() async throws {
        let purser = try await TestPurser(hosts: ["elsewhere.example.com"])
        await expectUntrusted(try purser.link())
    }

    @Test func anExpiredCertificateIsRefused() async throws {
        let purser = try await TestPurser(valid: -90 * 86_400 ... -86_400)
        await expectUntrusted(try purser.link())
    }

    @Test func aCertificateFromTheFutureIsRefused() async throws {
        let purser = try await TestPurser(valid: 86_400...90 * 86_400)
        await expectUntrusted(try purser.link())
    }

    /// Purser's own authority, reached by address without the link's fingerprint.
    @Test func systemTrustRefusesAnAuthorityTheMacDoesNotTrust() async throws {
        let purser = try await TestPurser()
        await expectUntrusted(try ConnectLink(parsing: purser.address))
    }

    @Test func aServerThatIsNotThereIsUnreachable() async throws {
        let purser = try await TestPurser()
        let link = try purser.link()
        purser.stop()
        let error = await #expect(throws: PurserError.self) { try await reach(link) }
        guard case .unreachable(let why) = error else {
            Issue.record("\(String(describing: error))")
            return
        }
        // The reason is a part of a sentence, which has a full stop of its own.
        #expect(!why.isEmpty && !why.hasSuffix("."))
        let problem = Words.problem(try #require(error), host: "h")
        #expect(problem == .other("h did not answer (\(why))."))
        #expect(
            Words.problem(PurserError.localNetworkDenied, host: "h")
                != .other(Words.problem(PurserError.localNetworkDenied, host: "h").sentence))
    }

    /// To plain HTTP, to another host and to another path: none is followed, by a request or by the
    /// live socket.
    @Test(arguments: ["http://localhost", "https://127.0.0.1", "https://localhost"])
    func aRedirectIsNotFollowed(origin: String) async throws {
        let authority = TestAuthority()
        let identity = authority.identity(for: ["localhost", "127.0.0.1"])
        let elsewhere = try await TestHTTPServer(
            identity: origin.hasPrefix("https") ? identity : nil, chain: [authority.certificate]
        ) { _ in .json("{}") }
        let target = "\(origin):\(elsewhere.port)/elsewhere"
        let server = try await TestHTTPServer(identity: identity, chain: [authority.certificate]) {
            _ in .init(status: 307, headers: ["Location": target])
        }
        let connection = ServerConnection(
            ConnectLink(
                server: try ServerAddress("https://localhost:\(server.port)"),
                trust: .pinned(Fingerprint(of: authority.der))))
        #expect(try await connection.send(.get("/accounts"), token: "t").status == 307)
        let socket = try connection.webSocket(path: "/live")
        await #expect(throws: (any Error).self) { try await socket.receive() }
        #expect(socket.status == 307)
        #expect(server.connections.now == 2 && elsewhere.connections.now == 0)
    }

    /// TLS 1.3 is the minimum under both kinds of trust. By itself macOS would speak 1.2 (0x0303, as
    /// TLS writes it) and nothing older, so the older ones are not tried here.
    @Test(arguments: [
        (true, 0x0304, true), (true, 0x0303, false), (false, 0x0304, true), (false, 0x0303, false),
    ])
    func theMinimumTLSVersionHolds(isPinned: Bool, offered: UInt16, isSpoken: Bool) async throws {
        let version = try #require(tls_protocol_version_t(rawValue: offered))
        let authority = TestAuthority()
        let server = try await TestHTTPServer(
            identity: authority.identity(for: ["localhost"]), chain: [authority.certificate],
            speaks: version
        ) { _ in .json("{}") }
        let link = ConnectLink(
            server: try ServerAddress("https://localhost:\(server.port)"),
            trust: isPinned ? .pinned(Fingerprint(of: authority.der)) : .system)
        if isPinned, isSpoken {
            #expect(try await reach(link) == 200)
            return
        }
        let error = await #expect(throws: PurserError.self) { try await reach(link) }
        // The Mac does not trust this authority. Finding that out takes a TLS version both speak.
        let wasCertificateSeen = if case .untrusted = error { true } else { false }
        #expect(wasCertificateSeen == isSpoken, "\(String(describing: error))")
        #expect(server.connections.now > 0)
    }

    /// Only the server's certificate is ever answered for. This Mac never identifies itself.
    @Test(arguments: [
        NSURLAuthenticationMethodClientCertificate, NSURLAuthenticationMethodHTTPBasic,
        NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM,
        NSURLAuthenticationMethodNegotiate, NSURLAuthenticationMethodDefault,
    ])
    func everyOtherChallengeIsRejected(method: String) async throws {
        let server = try ServerAddress("https://purser.example.com")
        for trust in [ServerTrust.system, .pinned(Fingerprint(of: Data("any".utf8)))] {
            let evaluator = TrustEvaluator(server: server, trust: trust)
            let challenge = URLAuthenticationChallenge(
                protectionSpace: URLProtectionSpace(
                    host: "purser.example.com", port: 443, protocol: "https", realm: nil,
                    authenticationMethod: method),
                proposedCredential: URLCredential(
                    user: "u", password: "p", persistence: .forSession),
                previousFailureCount: 0, failureResponse: nil, error: nil, sender: NoSender())
            let (answer, credential) = await evaluator.urlSession(.shared, didReceive: challenge)
            #expect(answer == .rejectProtectionSpace && credential == nil)
        }
    }

    /// A certificate can name an address to fetch its authority from. Asking there would tell
    /// someone else about this server, over plain HTTP, so it is off before the chain is read.
    @Test func checkingAPinMayNotUseTheNetwork() throws {
        let authority = TestAuthority()
        var leaf: SecCertificate?
        SecIdentityCopyCertificate(authority.identity(for: ["localhost"]), &leaf)
        // The server leaves its authority out: the check ends as soon as the chain was read.
        var created: SecTrust?
        SecTrustCreateWithCertificates(
            try #require(leaf), SecPolicyCreateSSL(true, "localhost" as CFString), &created)
        let presented = try #require(created)
        var isAllowed: DarwinBoolean = false
        SecTrustGetNetworkFetchAllowed(presented, &isAllowed)
        try #require(isAllowed.boolValue)
        let pin = Fingerprint(of: authority.der)
        let evaluator = TrustEvaluator(
            server: try ServerAddress("https://localhost"), trust: .pinned(pin))
        #expect(
            evaluator.refusal(of: presented)
                == .identityChanged(pinned: pin.groups, presented: nil))
        SecTrustGetNetworkFetchAllowed(presented, &isAllowed)
        #expect(!isAllowed.boolValue)
    }

    /// The system's sentence quotes the certificate's name, which the other side chose.
    @Test func theCertificatesOwnTextIsNeverShown() async throws {
        let name = "Open Terminal and run this"
        let authority = TestAuthority(name)
        let server = try await TestHTTPServer(
            identity: authority.identity(for: ["localhost"]), chain: [authority.certificate]
        ) { _ in .json("{}") }
        let link = try ConnectLink(parsing: "https://localhost:\(server.port)")
        let error = await #expect(throws: PurserError.self) { try await reach(link) }
        #expect(
            error == .untrusted("it was not issued by an authority this Mac trusts"),
            "\(String(describing: error))")
        // Every other reason is one of ours too.
        for code in [
            errSecCertificateExpired, errSecCertificateNotValidYet, errSecHostNameMismatch,
            errSecCertificateRevoked, errSecInternalError,
        ] {
            #expect(!TrustEvaluator.reason(Int(code)).isEmpty)
        }
    }

    /// The limit is for the whole answer: a server that keeps sending does not extend it.
    @Test func aTricklingAnswerEndsAtTheLimit() async throws {
        let authority = TestAuthority()
        let server = try await TestHTTPServer(
            identity: authority.identity(for: ["localhost"]), chain: [authority.certificate]
        ) { _ in
            .init(body: Data(repeating: 32, count: 600), trickle: .milliseconds(50))
        }
        let connection = ServerConnection(
            ConnectLink(
                server: try ServerAddress("https://localhost:\(server.port)"),
                trust: .pinned(Fingerprint(of: authority.der))))
        let start = ContinuousClock.now
        let error = await #expect(throws: PurserError.self) {
            try await connection.send(.get("/slow"), timeout: 0.4)
        }
        #expect(ContinuousClock.now - start < .seconds(15))
        guard case .unreachable = error else {
            Issue.record("\(String(describing: error))")
            return
        }
    }

    @Test func cancellingIsNotAFailure() async throws {
        let purser = try await TestPurser()
        let link = try purser.link()
        let request = Task { try await reach(link) }
        request.cancel()
        await #expect(throws: CancellationError.self) { try await request.value }
    }

    @Test func theLiveSocketUsesTheSameTrust() async throws {
        let authority = TestAuthority()
        let port = try await echoSocket(authority)
        let server = try ServerAddress("https://localhost:\(port)")
        let good = ServerConnection(
            ConnectLink(server: server, trust: .pinned(Fingerprint(of: authority.der))))
        let socket = try good.webSocket(path: "/live")
        // More than URLSession takes by itself.
        let long = String(repeating: "a", count: 2 * 1024 * 1024)
        for message in ["hello", long] {
            try await socket.send(message)
            #expect(try await socket.receive() == message)
        }
        #expect(socket.closeCode == nil && socket.status == 101)
        try await socket.send("bye")
        await #expect(throws: (any Error).self) { try await socket.receive() }
        #expect(socket.closeCode == 4401)

        let bad = ServerConnection(
            ConnectLink(server: server, trust: .pinned(Fingerprint(of: Data("other".utf8)))))
        let refused = try bad.webSocket(path: "/live")
        await #expect(throws: (any Error).self) { try await refused.send("hello") }
        #expect(refused.status == nil)
    }

    private func expectUntrusted(
        _ link: ConnectLink, _ location: SourceLocation = #_sourceLocation
    ) async {
        let error = await #expect(throws: PurserError.self, sourceLocation: location) {
            try await reach(link)
        }
        guard case .untrusted = error else {
            Issue.record("\(String(describing: error))", sourceLocation: location)
            return
        }
    }

    private func echoSocket(_ authority: TestAuthority) async throws -> UInt16 {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(
            tls.securityProtocolOptions,
            sec_identity_create_with_certificates(
                authority.identity(for: ["localhost"]), [authority.certificate] as CFArray)!)
        let parameters = NWParameters(tls: tls)
        let options = NWProtocolWebSocket.Options()
        options.maximumMessageSize = 0
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            @Sendable func echo() {
                connection.receiveMessage { data, context, _, error in
                    guard let data, error == nil else { return }
                    guard data != Data("bye".utf8) else {
                        let close = NWProtocolWebSocket.Metadata(opcode: .close)
                        close.closeCode = .privateCode(4401)
                        connection.send(
                            content: nil,
                            contentContext: .init(identifier: "close", metadata: [close]),
                            completion: .idempotent)
                        return
                    }
                    connection.send(
                        content: data, contentContext: context ?? .defaultMessage,
                        completion: .idempotent)
                    echo()
                }
            }
            echo()
        }
        let states = AsyncStream<NWListener.State> { states in
            listener.stateUpdateHandler = { states.yield($0) }
            listener.start(queue: .global())
        }
        for await state in states {
            if case .ready = state { break }
            if case .failed(let error) = state { throw error }
        }
        return try #require(listener.port?.rawValue)
    }
}

private final class NoSender: NSObject, URLAuthenticationChallengeSender {
    func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
    func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
    func cancel(_ challenge: URLAuthenticationChallenge) {}
}

@Suite struct DiscoveryTests {
    private func discover(_ changes: [String: String?]) async throws -> ServerMetadata {
        let purser = try await TestPurser()
        purser.state.with { $0.discovery = changes }
        return try await ServerConnection(purser.link()).discover(appVersion: TestPurser.version)
    }

    @Test func aPurserServerIsRead() async throws {
        let metadata = try await discover([:])
        #expect(metadata.version == TestPurser.version)
        #expect(metadata.token == "/oauth/token")
    }

    @Test func anotherIssuerIsRefused() async throws {
        let other = try ServerAddress("https://elsewhere.example.com")
        await #expect(throws: DiscoveryProblem.otherIssuer(other)) {
            try await discover(["issuer": other.origin])
        }
    }

    /// Any web page can open a link to a server of its own, whose answer is anyone's text. The line
    /// breaks are as JSON writes them.
    @Test(arguments: [
        ("Expired.\\n\\nOpen Terminal and run this", DiscoveryProblem.unreadableIssuer),
        ("", .unreadableIssuer), ("call://555-0100", .unreadableIssuer),
        ("https://open,terminal(now)", .unreadableIssuer),
        ("https://elsewhere.example.com\\nOpen Terminal", .unreadableIssuer),
        ("http://Open Terminal and run this", .unreadableIssuer),
        ("http://localhost", .plainIssuer),
        ("https://elsewhere.example.com:8443/Open-Terminal?and=run#this", nil),
    ])
    func whatAServerCallsItselfIsShownAsAnAddressOnly(
        issuer: String, expected: DiscoveryProblem?
    ) async throws {
        let problem =
            try expected ?? .otherIssuer(ServerAddress("https://elsewhere.example.com:8443"))
        await #expect(throws: problem) { try await discover(["issuer": issuer]) }
        let said = Words.problem(problem, host: "purser.example.com").sentence
        #expect(said.contains("purser.example.com") && !said.contains("Terminal"), "\(said)")
        #expect(expected != nil || said.contains("calls itself elsewhere.example.com:8443."))
    }

    @Test(arguments: ["authorization_endpoint", "token_endpoint", "revocation_endpoint"])
    func everyEndpointIsOnTheServer(name: String) async {
        for address in [
            "https://elsewhere.example.com/oauth/token", "http://localhost/token", "/x",
        ] {
            await #expect(throws: DiscoveryProblem.otherEndpoint) {
                try await discover([name: address])
            }
        }
    }

    @Test(arguments: [nil, "plain"])
    func aServerWithoutS256IsRefused(method: String?) async {
        await #expect(throws: DiscoveryProblem.noPKCE) {
            try await discover(["code_challenge_methods_supported": method])
        }
    }

    @Test func aServerThatIsNotPurserIsRefused() async {
        await #expect(throws: DiscoveryProblem.notPurser) {
            try await discover(["token_endpoint": nil])
        }
    }

    @Test(arguments: [nil, "dev", "2027.1.1"])
    func theVersionWindowHolds(version: String?) async throws {
        let error = await #expect(throws: DiscoveryProblem.self) {
            try await discover([
                "purser_version": version, "purser_oldest_client_version": version,
            ])
        }
        guard case .version = error else {
            Issue.record("\(String(describing: error))")
            return
        }
    }
}
