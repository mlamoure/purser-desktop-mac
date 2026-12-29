import Foundation
import PurserAPI
import Testing

@testable import PurserKit

@MainActor @Suite struct AppSessionTests {
    @Test func syntheticDataFillsTheSession() async throws {
        try await withMac { mac in
            let session = AppSession(connect: mac.launch(), synthetic: SyntheticBackend(rows: 20))
            #expect(session.stage == .signedOut && session.accounts.isEmpty)
            session.start()
            #expect(session.stage == .signedIn && session.client != nil)
            await eventually("reads everything") {
                session.hasReadAccounts && session.today != nil && session.person != nil
                    && session.attentionCount > 0 && session.bankSync != .none
            }
            #expect(session.groups.flatMap(\.accounts).count == session.accounts.count)
            #expect(session.person?.isAdministrator == true)
            let first = try #require(session.accounts.first)
            #expect(session.title(of: .account(first.id, transaction: nil)) == first.name)
            #expect(session.title(of: .account("gone", transaction: nil)) == "Account")
        }
    }

    @Test func anInertCopySaysSo() async throws {
        try await withMac { mac in
            let usual = AppSession(connect: mac.launch(), synthetic: SyntheticBackend(rows: 20))
            usual.start()
            await eventually("reads the person") { usual.person != nil }
            #expect(!usual.isInert && usual.sync?.isInert == false)
            let copy = AppSession(
                connect: mac.launch(), synthetic: SyntheticBackend(rows: 20, scene: .inert))
            copy.start()
            await eventually("reads the person") { copy.person != nil }
            #expect(copy.isInert && copy.sync?.isInert == true)
            copy.end()
            #expect(!copy.isInert)
        }
    }

    @Test func aSignInFillsItAndSigningOutEmptiesIt() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            let session = AppSession(connect: try await signedIn(mac, purser))
            session.start()
            await eventually("follows the sign-in") { session.stage == .signedIn }
            weak let reads = session.reads
            #expect(reads != nil)
            await session.connect.signOut()
            await eventually("follows the sign-out") { session.stage == .signedOut }
            #expect(session.reads == nil && session.client == nil && session.accounts.isEmpty)
            await eventually("lets go of the live connection") { reads == nil }
        }
    }

    @Test func aStoredSignInConnectsAndAnAbsentServerIsOffline() async throws {
        let purser = try await TestPurser()
        try await withMac { mac in
            _ = try await signedIn(mac, purser)
            let session = AppSession(connect: mac.launch())
            // What a window restored at launch shows, before and after `start`.
            #expect(session.stage == .connecting)
            session.start()
            #expect(session.stage == .connecting)
            await eventually("resumes") { session.stage == .signedIn }
        }
        try await withMac { mac in
            let gone = try ConnectLink(parsing: "https://127.0.0.1:1")
            Pairing(link: gone, deviceName: "Mac").save(to: mac.preferences)
            mac.store.write("purser_rt_synthetic", server: gone.server.origin)
            let session = AppSession(connect: mac.launch())
            session.start()
            await eventually("gives up") {
                if case .offline(let problem) = session.stage {
                    problem.contains("127.0.0.1:1 did not answer")
                } else {
                    false
                }
            }
        }
    }

    #if DEBUG
        @Test func aTestLinkIsPairedWithoutTouchingThePersons() async throws {
            let purser = try await TestPurser()
            try await withMac { mac in
                _ = try await signedIn(mac, purser)
                let token = try #require(
                    mac.store.read(server: try purser.link().server.origin))
                let session = AppSession(
                    options: LaunchOptions(environment: [
                        "PURSER_TEST_LINK": purser.pinnedLink,
                        "PURSER_TEST_REFRESH_TOKEN": token,
                    ]), appVersion: TestPurser.version, openURL: { _ in })
                #expect(session.connect.server == (try purser.link()))
                #expect(Pairing.load(from: .standard) == nil)
                session.start()
                await eventually("signs in") { session.stage == .signedIn }
            }
        }
    #endif

    @Test func whenTheBanksLastSynced() throws {
        typealias Connection = Components.Schemas.ConnectionOut
        let early = Date(timeIntervalSince1970: 1_000_000)
        let late = early.addingTimeInterval(3_600)
        func connection(_ status: String, _ at: Date?) -> Connection {
            Connection(
                createdAt: early, id: "c", lastFetchAt: at, provider: "simplefin", status: status)
        }
        #expect(AppSession.sync([]) == .none)
        #expect(AppSession.sync([connection("disabled", late)]) == .none)
        #expect(AppSession.sync([connection("active", nil)]) == .never)
        let sync = AppSession.sync([
            connection("active", early), connection("error", late), connection("active", nil),
        ])
        #expect(sync == .last(late))
        let values = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)
        #expect(
            sync.words(values, now: late.addingTimeInterval(840)) == "Banks synced 14 minutes ago")
        #expect(AppSession.BankSync.never.words(values, now: late) == "Banks not synced yet")
        #expect(AppSession.BankSync.none.words(values, now: late) == nil)
    }
}
