import Foundation
import PurserAPI
import Testing

@testable import PurserKit

/// The synthetic server's syncs and new accounts, which the app's own UI tests rely on.
@MainActor @Suite struct SyntheticAccountsTests {
    private let purser = PurserClient(SyntheticBackend(rows: 20))

    private func connections() async throws -> [BankConnection] {
        try await purser.get(
            .get("/connections"), as: [Components.Schemas.HealthOut].self
        ).map(BankConnection.init)
    }

    @Test func threeSyncsBringRowsThenNothingThenAFailure() async throws {
        let sync = AccountSync(client: purser, clock: TestClock()) {}
        sync.take(try await connections())
        #expect(sync.canStart(.every))
        let window = NSObject()
        var lines: [String] = []
        for _ in 0..<3 {
            sync.start(.every, from: ObjectIdentifier(window))
            await eventually("ends") { !sync.isSyncing }
            lines.append(sync.results[ObjectIdentifier(window)]?.words(Samples.values) ?? "")
        }
        #expect(lines[0] == "3 new transactions · 2 connections synced")
        #expect(lines[1] == "No new transactions · 2 connections synced")
        #expect(
            lines[2].hasPrefix(
                "No new transactions · 1 of 2 connections synced · SimpleFIN did not sync: "))
        sync.take(try await connections())
        #expect(!sync.canStart(.every) && sync.limit(.every, Samples.values) != nil)
    }

    @Test func oneAccountsSyncIsAboutIt() async throws {
        let accounts = try await purser.call {
            try await $0.listAccounts(query: .init(includeBalances: true)).ok.body.json
        }
        let fed = try #require(accounts.first { $0.connectionId != nil })
        let sync = AccountSync(client: purser, clock: TestClock()) {}
        sync.take(try await connections())
        let window = NSObject()
        sync.start(
            .account(fed.id, connection: try #require(fed.connectionId)),
            from: ObjectIdentifier(window))
        await eventually("ends") { !sync.isSyncing }
        #expect(
            sync.results[ObjectIdentifier(window)]?.words(Samples.values) == "3 new transactions")
    }

    @Test func aNewAccountIsListedAndItsPathIsTaken() async throws {
        var new = NewAccount()
        new.form = .asset
        new.name = "Example Boat"
        new.assetKind = "boat"
        new.price = Money("12500.00")
        let today = try #require(LedgerDay("2026-12-26"))
        let made = try await new.create(purser, today: today)
        #expect(made.alert == nil)
        let listed = try await purser.call {
            try await $0.listAccounts(query: .init(includeBalances: true)).ok.body.json
        }.map(ListedAccount.init)
        let boat = try #require(listed.first { $0.id == made.id })
        #expect(boat.assetKind == "boat" && boat.summary.balance == Money("12500"))
        await #expect(throws: PurserError.self) { try await new.create(purser, today: today) }
    }
}
