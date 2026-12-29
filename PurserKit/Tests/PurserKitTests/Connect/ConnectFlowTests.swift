import Foundation
import OSLog
import Testing

@testable import PurserKit

@MainActor @Suite struct ConnectFlowTests {
    @Test func fromALinkToASignedInDeviceAndARelaunch() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            let flow = mac.launch()
            #expect(flow.step == .link(problem: nil))
            flow.open(purser.pinnedLink)
            #expect(flow.step == .checking)
            await eventually("asks") { flow.step != .checking }
            #expect(
                flow.step == .confirm(try purser.link(), serverVersion: TestPurser.version))
            // Nothing is trusted yet.
            #expect(flow.server == nil && Pairing.load(from: mac.preferences) == nil)
            flow.trustServer(try purser.link())
            #expect(flow.server == (try purser.link()))

            var opened: URL?
            mac.browserAnswers(purser)
            let answer = mac.browser
            mac.browser = { url in
                opened = url
                answer(url)
            }
            flow.deviceName = "  Desk\n7 "
            flow.signIn()
            await eventually("signs in") { flow.step == .signedIn }
            #expect(opened?.absoluteString.contains("device_name=Desk%207") == true)
            let grant = try #require(flow.grant)
            #expect(try await grant.send(.get("/accounts")).status == 200)
            await eventually("reports memory") { flow.tokenIsMemoryOnly }

            let again = mac.launch()
            #expect(again.step == .resuming && again.deviceName == "Desk 7")
            again.resume()
            await eventually("resumes") { again.step == .signedIn }
            #expect(try await #require(again.grant).send(.get("/accounts")).status == 200)
            #expect(purser.refreshes == 1)
            purser.expectNoReuse()
        }
    }

    @Test func cancellingTheConfirmationTrustsNothing() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            let flow = mac.launch()
            flow.open(purser.pinnedLink)
            await eventually("asks") { if case .confirm = flow.step { true } else { false } }
            flow.cancel()
            #expect(flow.step == .link(problem: nil))
            flow.trustServer(try purser.link())
            #expect(flow.server == nil && flow.step == .link(problem: nil))
        }
    }

    @Test func aWrongFingerprintAndAWrongVersionAreExplained() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            let flow = mac.launch()
            flow.open("http://purser.example.com")
            #expect(problem(flow)?.contains("HTTPS only") == true)
            let other = TestAuthority("Someone else").fingerprint
            flow.open("purser://connect?url=\(purser.address)&fp=sha256:\(other)")
            await eventually("refuses") { problem(flow) != nil }
            #expect(problem(flow)?.contains("did not present the certificate authority") == true)
            flow.open(purser.address)
            await eventually("refuses") { problem(flow) != nil }
            #expect(problem(flow)?.contains("does not trust the certificate") == true)
            let old = mac.launch(version: "2026.12.1")
            old.open(purser.pinnedLink)
            await eventually("refuses") { problem(old) != nil }
            #expect(problem(old)?.contains("Update Purser for Mac to") == true)
        }
    }

    /// The system no longer stops plain HTTP for this app, so nothing may even connect.
    @Test func plainHTTPIsRefusedBeforeConnecting() async throws {
        let server = try await TestHTTPServer(identity: nil) { _ in .json("{}") }
        let plain = "http://localhost:\(server.port)"
        try await withMac { mac in
            let flow = mac.launch()
            for input in [
                plain, "ws://localhost:\(server.port)", "purser://connect?url=\(plain)",
                "purser://connect?url=\(plain)&trust=system",
            ] {
                flow.open(input)
                #expect(flow.step != .checking && problem(flow) != nil, "\(input)")
            }
            mac.preferences.set(
                ["address": plain, "trust": "system", "deviceName": "desk"],
                forKey: "PairedServer")
            #expect(mac.launch().server == nil)
        }
        let address = try ServerAddress("https://localhost:\(server.port)")
        for scheme in ["http", "ws", "ftp"] {
            #expect(throws: PurserError.self) { try address.url("/live", scheme: scheme) }
        }
        #expect(try address.url("/live", scheme: "wss").scheme == "wss")
        try await Task.sleep(for: .milliseconds(100))
        #expect(server.connections.now == 0)
    }

    @Test func aRefusalInTheBrowserReturnsToSignIn() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            let flow = try await signedIn(mac, purser)
            #expect(await flow.signOut())
            for answer in ["error=access_denied", "code=stale-code"] {
                mac.browserAnswers(purser, answer)
                flow.signIn()
                await eventually("says why") { problem(flow) != nil }
                #expect(flow.grant == nil)
            }
        }
    }

    @Test func cancellingTheWaitReturnsToSignIn() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            let flow = mac.launch()
            flow.open(purser.pinnedLink)
            await eventually("asks") { if case .confirm = flow.step { true } else { false } }
            flow.trustServer(try purser.link())
            flow.signIn()
            var address: URL?
            await eventually("waits") {
                if case .waiting(let url) = flow.step { address = url }
                return address != nil
            }
            flow.cancel()
            #expect(flow.step == .signIn(problem: nil))
            // The browser comes back too late.
            mac.browserAnswers(purser)
            mac.browser(try #require(address))
            try await Task.sleep(for: .milliseconds(100))
            #expect(flow.step == .signIn(problem: nil) && flow.grant == nil)
        }
    }

    @Test func aSignInEndedByTheServerKeepsTheServer() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            let flow = try await signedIn(mac, purser)
            purser.state.with { state in
                state.isRevoked = true
                state.accessToken = nil
            }
            _ = try? await flow.grant?.send(.get("/accounts"))
            await eventually("signs out") { flow.grant == nil }
            #expect(problem(flow)?.contains("You were signed out") == true)
            #expect(flow.server == (try purser.link()))
            #expect(mac.store.read(server: purser.address) == nil)
        }
    }

    @Test func signingOutTellsTheServerAndKeepsThePairing() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            let flow = try await signedIn(mac, purser)
            #expect(await flow.signOut())
            #expect(flow.step == .signIn(problem: nil) && flow.grant == nil)
            #expect(purser.state.with { $0.revocations } == 1)
            #expect(mac.store.read(server: purser.address) == nil)
            #expect(mac.launch().server == (try purser.link()))
        }
    }

    @Test func signingOutWorksWithoutTheServer() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            let flow = try await signedIn(mac, purser)
            purser.stop()
            #expect(await flow.signOut() == false)
            #expect(flow.step == .signIn(problem: nil))
            #expect(mac.store.read(server: purser.address) == nil)
        }
    }

    @Test func aServerThatIsAwayIsOfflineAndKeepsTheSignIn() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            _ = try await signedIn(mac, purser)
            purser.state.with { $0.isUnavailable = true }
            let flow = mac.launch()
            flow.resume()
            await eventually("is offline") { if case .offline = flow.step { true } else { false } }
            #expect(mac.store.read(server: purser.address) != nil)
            purser.state.with { $0.isUnavailable = false }
            flow.tryAgain()
            await eventually("resumes") { flow.step == .signedIn }
            #expect(purser.state.with { !$0.wasReused })
        }
    }

    @Test func aLateRefusalDoesNotReplaceWhatThePersonDidNext() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            _ = try await signedIn(mac, purser)
            let gate = TestPurser.Gate()
            purser.state.with { state in
                state.isRevoked = true
                state.gate = gate
            }
            let flow = mac.launch()
            flow.resume()
            await eventually("refreshes") { purser.refreshes == 1 }
            flow.cancel()
            gate.open()
            let stopped = flow.step
            await eventually("forgets") { mac.store.read(server: purser.address) == nil }
            try await Task.sleep(for: .milliseconds(50))
            #expect(flow.step == stopped)
            flow.tryAgain()
            await eventually("asks to sign in") { problem(flow)?.contains("signed out") == true }
            // And the person can sign in again.
            flow.signIn()
            await eventually("signs in") { flow.step == .signedIn }
        }
    }

    @Test func leavingAServerThatIsAwayTellsItWhenItCan() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            _ = try await signedIn(mac, purser)
            purser.state.with { $0.isUnavailable = true }
            let flow = mac.launch()
            flow.resume()
            await eventually("is offline") { if case .offline = flow.step { true } else { false } }
            flow.rePair()
            #expect(flow.step == .link(problem: nil) && flow.server == nil)
            await eventually("tells it") { purser.state.with { $0.revocations } == 1 }
            #expect(mac.store.read(server: purser.address) == nil)
        }
    }

    /// The server's own authority was replaced, or someone stands between.
    @Test func aChangedAuthorityIsNeverAccepted() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            _ = try await signedIn(mac, purser)
            let pinned = TestAuthority("The one before")
            Pairing(
                link: ConnectLink(
                    server: try purser.link().server, trust: .pinned(Fingerprint(of: pinned.der))),
                deviceName: "desk"
            ).save(to: mac.preferences)
            let flow = mac.launch()
            let changed = ConnectStep.identityChanged(
                pinned: Fingerprint(of: pinned.der).groups,
                presented: try purser.link().fingerprintGroups)
            flow.resume()
            await eventually("stops") { flow.step == changed }
            flow.tryAgain()
            await eventually("tries") { flow.step == .resuming }
            await eventually("stops again") { flow.step == changed }
            #expect(purser.refreshes == 0)
            // Neither an address nor a new link gets past the pin.
            flow.open(purser.address)
            await eventually("stops at an address") { flow.step == changed }
            flow.open(purser.pinnedLink)
            #expect(flow.step == changed && flow.linkProblem?.sentence.contains("Re-pair") == true)
            flow.trustServer(try purser.link())
            #expect(flow.step == changed && flow.server?.pin == Fingerprint(of: pinned.der))

            flow.rePair()
            #expect(flow.step == .link(problem: nil) && flow.server == nil)
            await eventually("forgets") { mac.store.read(server: purser.address) == nil }
            #expect(purser.state.with { $0.revocations } == 0)
            flow.open(purser.pinnedLink)
            await eventually("asks") { if case .confirm = flow.step { true } else { false } }
        }
    }

    @Test func signingOutBeforeTheServerAnsweredForgetsTheSignIn() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            _ = try await signedIn(mac, purser)
            purser.stop()
            let flow = mac.launch()
            flow.resume()
            await eventually("is offline") { if case .offline = flow.step { true } else { false } }
            #expect(await flow.signOut() == false)
            #expect(flow.step == .signIn(problem: nil))
            #expect(mac.store.read(server: purser.address) == nil)
            // Nothing is left to tell the server about.
            #expect(await flow.signOut())
        }
    }

    @Test func signingOutWhileResumingWins() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            _ = try await signedIn(mac, purser)
            let flow = mac.launch()
            flow.resume()
            #expect(await flow.signOut() == false)
            try await Task.sleep(for: .milliseconds(200))
            #expect(flow.step == .signIn(problem: nil) && flow.grant == nil)
            #expect(mac.store.read(server: purser.address) == nil)
        }
    }

    @Test func cancellingDuringTheExchangeSignsTheDeviceOutThere() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            let flow = try await signedIn(mac, purser)
            await flow.signOut()
            let gate = TestPurser.Gate()
            purser.state.with { $0.exchangeGate = gate }
            let before = purser.state.with { $0.revocations }
            flow.signIn()
            await eventually("exchanges") { purser.state.with { $0.exchanges } == 2 }
            flow.cancel()
            gate.open()
            await eventually("tells it") { purser.state.with { $0.revocations } == before + 1 }
            #expect(purser.state.with { $0.isRevoked })
            #expect(flow.step == .signIn(problem: nil) && flow.grant == nil)
            #expect(mac.store.read(server: purser.address) == nil)
        }
    }

    @Test func aCancelledSignInLeavesTheNextOneAlone() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            let flow = try await signedIn(mac, purser)
            await flow.signOut()
            let gate = TestPurser.Gate()
            purser.state.with { $0.exchangeGate = gate }
            flow.signIn()
            await eventually("exchanges") { purser.state.with { $0.exchanges } == 2 }
            flow.cancel()
            flow.signIn()
            await eventually("signs in") { flow.step == .signedIn }
            let grant = try #require(flow.grant)
            #expect(purser.state.with { $0.revocations } == 1)
            gate.open()
            await eventually("ends the cancelled one") { purser.state.with { $0.revocations } == 2 }
            try await Task.sleep(for: .milliseconds(50))
            #expect(flow.step == .signedIn && flow.grant === grant)
            #expect(try await grant.send(.get("/accounts")).status == 200)
            #expect(
                mac.store.read(server: purser.address)
                    == purser.state.with { $0.refreshToken })
        }
    }

    @Test func anotherServerReplacesThisOneOnlyWhenTrusted() async throws {
        let first = try await TestPurser()
        let second = try await TestPurser()
        try await withMac { mac in
            let flow = try await signedIn(mac, first)
            flow.open(second.pinnedLink)
            await eventually("asks") { if case .confirm = flow.step { true } else { false } }
            #expect(flow.server == (try first.link()) && flow.grant != nil)
            flow.trustServer(try second.link())
            #expect(flow.server == (try second.link()) && flow.grant == nil)
            await eventually("signs out of the first") {
                first.state.with { $0.revocations } == 1
                    && mac.store.read(server: first.address) == nil
            }
        }
    }

    /// The preferences were lost and the Keychain was not. What was stored was given under another
    /// trust, so the server that is trusted now never sees it.
    @Test func aSignInFromAnEarlierPairingIsNotSentToANewOne() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            _ = try await signedIn(mac, purser)
            #expect(mac.store.read(server: purser.address) != nil)
            mac.forget()
            let flow = mac.launch()
            flow.open(purser.pinnedLink)
            await eventually("asks") { if case .confirm = flow.step { true } else { false } }
            #expect(mac.store.read(server: purser.address) != nil, "nothing is trusted yet")
            flow.trustServer(try purser.link())
            // What would use it: the link again, and the next launch.
            flow.open(purser.pinnedLink)
            await eventually("asks to sign in") { flow.step == .signIn(problem: nil) }
            #expect(mac.store.read(server: purser.address) == nil)
            let again = mac.launch()
            again.resume()
            await eventually("asks to sign in") { again.step == .signIn(problem: nil) }
            #expect(purser.refreshes == 0)
            flow.signIn()
            await eventually("signs in") { flow.step == .signedIn }
            #expect(mac.store.read(server: purser.address) != nil)
        }
    }

    @Test func noTokenReachesTheLog() async throws {
        let start = Date()
        let purser = try await TestPurser()
        try await withMac { mac in
            let flow = try await signedIn(mac, purser)
            _ = try await flow.grant?.unauthorized(generation: 1)
            purser.state.with { $0.isRevoked = true }
            _ = try? await flow.grant?.unauthorized(generation: 2)
            await eventually("signs out") { flow.grant == nil }
        }
        let secrets = ["purser_rt", "access-secret", "good-code"]
        // The log can be read a moment late. Once the last line is there, the others are too.
        let last = "last line \(UUID().uuidString)"
        Logger(subsystem: "PurserKitTests", category: "log").notice("\(last, privacy: .public)")
        for _ in 0..<4 {
            let lines = await logged([last, "ended this sign-in"] + secrets, since: start)
            guard let lines, lines.contains(last) else {
                try await Task.sleep(for: .seconds(1))
                continue
            }
            #expect(lines.contains { $0.contains("ended this sign-in") })
            for secret in secrets {
                #expect(!lines.contains { $0.contains(secret) }, "\(secret)")
            }
            return
        }
        // Now and then it answers nobody for a minute, which says nothing about this app.
        withKnownIssue { Issue.record("macOS did not hand out its log, so it was not checked") }
    }

    /// What this process logged with any of these words, the system's own frameworks included. Nil
    /// when macOS does not answer within eight seconds: the call has no limit of its own, so it gets
    /// a thread it can keep.
    @concurrent private func logged(_ words: [String], since start: Date) async -> [String]? {
        let (answers, answer) = AsyncStream.makeStream(of: [String]?.self)
        Thread.detachNewThread {
            let any = NSCompoundPredicate(
                orPredicateWithSubpredicates: words.map {
                    NSPredicate(format: "composedMessage CONTAINS %@", $0)
                })
            let log = try? OSLogStore(scope: .currentProcessIdentifier)
            let entries = try? log?.getEntries(at: log?.position(date: start), matching: any)
            answer.yield(entries?.map(\.composedMessage))
        }
        let limit = Task {
            try await Task.sleep(for: .seconds(8))
            answer.yield(nil)
        }
        defer { limit.cancel() }
        return await answers.first { _ in true } ?? nil
    }
}
