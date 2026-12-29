import Foundation
import Testing

@testable import PurserKit

/// Links that arrive while the app is doing something else. Any web page can open one.
@MainActor @Suite struct LinkTests {
    @Test func aLinkForTheSameServerChangesNothing() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            let flow = try await signedIn(mac, purser)
            let grant = flow.grant
            for input in [purser.pinnedLink, purser.address] {
                flow.open(input)
                #expect(flow.step == .signedIn && flow.grant === grant)
            }
        }
    }

    /// Any web page can open a link, so one that names another authority is no news about the
    /// server.
    @Test func aLinkWithAnotherFingerprintRaisesNoAlarm() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            let flow = try await signedIn(mac, purser)
            let grant = flow.grant
            let zeros = String(repeating: "0", count: 64)
            flow.open("purser://connect?url=\(purser.address)&fp=sha256:\(zeros)")
            #expect(flow.step == .signedIn && flow.grant === grant)
            #expect(flow.linkProblem?.sentence.contains("another certificate authority") == true)
            #expect(flow.server == (try purser.link()))
            // The next good link clears it.
            flow.open(purser.pinnedLink)
            #expect(flow.step == .signedIn && flow.linkProblem == nil)
            // Neither does one that cannot be read, or one that asks for less.
            for link in ["purser://connect?url=junk", "purser://other"] {
                flow.open(link)
                #expect(flow.step == .signedIn && flow.linkProblem != nil)
            }
        }
    }

    /// The two ways to name a server the Mac trusts. Only an address was certainly typed here.
    @Test func aLinkIsConfirmedEvenWithSystemTrust() async throws {
        let metadata = ServerMetadata(
            authorize: "/a", token: "/t", revoke: "/r", version: TestPurser.version)
        try await withMac { mac in
            @MainActor func launch() -> ConnectFlow {
                mac.forget()
                return ConnectFlow(
                    store: mac.store, openURL: { _ in }, preferences: mac.preferences,
                    appVersion: TestPurser.version, discover: { _, _ in metadata })
            }
            let link = try ConnectLink(parsing: "https://a.example.com")
            for input in [
                "purser://connect?url=https://a.example.com&trust=system",
                "  PURSER://connect?url=https://a.example.com",
            ] {
                let flow = launch()
                flow.open(input)
                await eventually("asks") { flow.step != .checking }
                #expect(flow.step == .confirm(link, serverVersion: TestPurser.version))
                #expect(flow.server == nil)
            }
            let flow = launch()
            flow.open("a.example.com")
            await eventually("pairs") { flow.step == .signIn(problem: nil) }
            #expect(flow.server == link)
            // Leaving a server is asked about, however the other one was named.
            flow.open("https://b.example.com")
            await eventually("asks") { flow.step != .checking }
            #expect(
                flow.step
                    == .confirm(
                        try ConnectLink(parsing: "https://b.example.com"),
                        serverVersion: TestPurser.version))
            #expect(flow.server == link)
        }
    }

    /// A web page opens a link to a server that does not answer, or not as the link says.
    private func badLinks(_ other: TestPurser) -> [String] {
        let zeros = String(repeating: "0", count: 64)
        return [
            "purser://connect?url=\(other.address)&fp=sha256:\(zeros)",
            "purser://connect?url=\(other.address)&trust=system",
            "purser://connect?url=https://localhost:1&trust=system",
        ]
    }

    @Test func aFailedLinkLeavesTheSignInAsItWas() async throws {
        let purser = try await TestPurser()
        let other = try await TestPurser()
        try await withMac { mac in
            let flow = try await signedIn(mac, purser)
            let grant = flow.grant
            for link in badLinks(other) {
                flow.open(link)
                await eventually("returns") { flow.step == .signedIn }
                #expect(flow.linkProblem != nil && flow.grant === grant)
                #expect(flow.linkProblem?.sentence.contains("intercepting") == false)
            }
            // Also when it comes in before the server answered, or while it is away.
            let again = mac.launch()
            again.resume()
            again.open(badLinks(other)[0])
            await eventually("resumes") { again.step == .signedIn }
            #expect(again.linkProblem != nil)

            purser.state.with { $0.isUnavailable = true }
            let away = mac.launch()
            away.resume()
            await eventually("is offline") { if case .offline = away.step { true } else { false } }
            away.open(badLinks(other)[0])
            await eventually("fails") { away.linkProblem != nil }
            await eventually("is offline") { if case .offline = away.step { true } else { false } }
            #expect(away.linkProblem != nil)
            #expect(mac.store.read(server: purser.address) != nil)
        }
    }

    @Test func cancellingALinkReturnsToTheStoredSignIn() async throws {
        let purser = try await TestPurser()
        let other = try await TestPurser()
        try await withMac { mac in
            _ = try await signedIn(mac, purser)
            let flow = mac.launch()
            flow.resume()
            flow.open(other.pinnedLink)
            flow.cancel()
            await eventually("resumes") { flow.step == .signedIn }

            let late = mac.launch()
            late.resume()
            late.open(other.pinnedLink)
            await eventually("asks") { if case .confirm = late.step { true } else { false } }
            late.cancel()
            await eventually("resumes") { late.step == .signedIn }
            #expect(late.server == (try purser.link()))
            purser.expectNoReuse()
        }
    }

    /// Going to `signIn` would offer to replace a sign-in that is still good.
    @Test func cancellingAResumeKeepsTheStoredSignIn() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            _ = try await signedIn(mac, purser)
            let flow = mac.launch()
            flow.resume()
            flow.cancel()
            if case .offline = flow.step {} else { Issue.record("\(flow.step)") }
            #expect(mac.store.read(server: purser.address) != nil)
            flow.tryAgain()
            await eventually("resumes") { flow.step == .signedIn }
        }
    }

    @Test func aLinkDoesNotEndTheWaitForTheBrowser() async throws {
        let purser = try await TestPurser()
        let other = try await TestPurser()
        try await withMac { mac in
            let flow = try await signedIn(mac, purser)
            await flow.signOut()
            mac.browser = { _ in }
            flow.signIn()
            for link in [other.pinnedLink, purser.pinnedLink] {
                flow.open(link)
                #expect(flow.step == .checking)
            }
            var address: URL?
            await eventually("waits") {
                if case .waiting(let url) = flow.step { address = url }
                return address != nil
            }
            flow.open(other.pinnedLink)
            #expect(flow.step == .waiting(authorizeURL: try #require(address)))
            #expect(flow.linkProblem != nil)
            mac.browserAnswers(purser)
            mac.browser(try #require(address))
            await eventually("signs in") { flow.step == .signedIn }
        }
    }

    @Test func aServerWithOnlyOldTLSIsExplained() async throws {
        let authority = TestAuthority()
        let server = try await TestHTTPServer(
            identity: authority.identity(for: ["localhost"]), chain: [authority.certificate],
            speaks: .TLSv12
        ) { _ in .json("{}") }
        try await withMac { mac in
            for trust in ["trust=system", "fp=sha256:\(authority.fingerprint)"] {
                let flow = mac.launch()
                flow.open("purser://connect?url=https://localhost:\(server.port)&\(trust)")
                await eventually("refuses") { problem(flow) != nil }
                #expect(problem(flow)?.contains("needs TLS 1.3") == true, "\(problem(flow) ?? "")")
            }
        }
    }

    @Test func onlyTheDisplayedServerIsTrusted() async throws {
        let shown = try await TestPurser()
        let other = try await TestPurser()
        try await withMac { mac in
            let flow = mac.launch()
            flow.open(shown.pinnedLink)
            await eventually("asks") { if case .confirm = flow.step { true } else { false } }
            let asked = flow.step
            flow.open(other.pinnedLink)
            try await Task.sleep(for: .milliseconds(100))
            #expect(flow.step == asked && flow.linkProblem != nil)
            flow.trustServer(try other.link())
            #expect(flow.server == nil && flow.step == asked)
            // The same link again changes nothing and is no problem.
            flow.open(shown.pinnedLink)
            #expect(flow.step == asked && flow.linkProblem == nil)
            flow.trustServer(try shown.link())
            #expect(flow.server == (try shown.link()))
        }
    }
}
