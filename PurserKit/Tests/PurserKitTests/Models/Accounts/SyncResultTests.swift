import Foundation
import PurserAPI
import Testing

@testable import PurserKit

/// The line a sync leaves, case by case as the web's and the Linux client's tests.
@Suite struct SyncResultTests {
    typealias Account = SyncEntry.Account

    private func entry(
        _ id: String, _ accounts: [Account] = [], by provider: String = "simplefin",
        failure: String? = nil, issues: Bool = false
    ) -> SyncEntry {
        SyncEntry(
            connection: id, provider: provider, failure: failure, accounts: accounts,
            hasIssues: issues)
    }

    private func words(_ entries: [SyncEntry], of account: String? = nil) -> String {
        SyncResult.entries(entries, account: account).words(Samples.values)
    }

    @Test func itSaysWhatCame() {
        let two = [
            entry("1", [Account(id: "a-1", imported: 4)]),
            entry("2", [Account(id: "a-2", imported: 0)], by: "plaid"),
        ]
        #expect(words(two) == "4 new transactions · 2 connections synced")
        #expect(words([entry("1")]) == "No new transactions · 1 connection synced")
        let several = entry(
            "1", [Account(id: "a-1", imported: 2), Account(id: "a-2", imported: 3)])
        #expect(words([several]) == "5 new transactions · 1 connection synced")
    }

    @Test func aFailedConnectionIsNamedWithTheServersWords() {
        let entries = [
            entry("1", failure: "Bridge rate limit reached (24 fetches/day); try later"),
            entry("2", [Account(id: "a", imported: 1)]),
        ]
        #expect(
            words(entries)
                == "1 new transaction · 1 of 2 connections synced · SimpleFIN did not sync: "
                + "Bridge rate limit reached (24 fetches/day); try later")
        #expect(SyncResult.entries(entries, account: nil).concernsConnections)
    }

    @Test func eachServiceThatReportedSomethingIsNamedOnce() {
        let entries = [
            entry("1", issues: true), entry("2", issues: true),
            entry("3", by: "plaid", issues: true),
        ]
        #expect(
            words(entries)
                == "No new transactions · 3 connections synced · "
                + "SimpleFIN and Plaid reported with the latest sync")
        #expect(SyncResult.entries(entries, account: nil).concernsConnections)
        #expect(!SyncResult.entries([entry("1")], account: nil).concernsConnections)
    }

    @Test func oneAccountsLineIsAboutThatAccount() throws {
        let day = try #require(LedgerDay("2026-11-16"))
        let found = entry(
            "1", [Account(id: "a-1", imported: 2), Account(id: "a-2", imported: 0, bankDay: day)])
        #expect(words([found], of: "a-1") == "2 new transactions")
        #expect(
            words([found], of: "a-2") == "No new transactions · Bank last reported Nov 16, 2026")
        #expect(words([found], of: "a-3") == "No new transactions")
    }

    @Test func aRefusalIsTheServersSentence() {
        let refusal = PurserError.refused(
            status: 422, code: nil, message: "the bank said no", retryAfter: nil)
        let result = SyncResult.failed(ErrorWords(refusal))
        #expect(result.words(Samples.values) == "Sync failed: The bank said no.")
    }

    // MARK: An outage

    private func repair(
        deferred: String = "null", unreachable: String = "null", imported: Int = 12
    ) throws -> GapRepair {
        let json = """
            {"raw_fetch_id":"rf-2","imported":0,"skipped":0,"unmapped_accounts":0,
            "voided_pendings":0,"errors":[],"issues":[],"gap_repair":{
            "accounts":["assets.checking"],"start":"2026-03-01","end":"2026-05-28",
            "unreachable_before":\(unreachable),"deferred":\(deferred),"imported":\(imported)}}
            """
        let answer = try JSONDecoder().decode(
            Components.Schemas.SyncOut.self, from: Data(json.utf8))
        return try #require(answer.gapRepair.flatMap(GapRepair.init))
    }

    private func words(_ repair: GapRepair) -> String {
        repair.words(Samples.values) { $0 == "assets.checking" ? "Checking" : $0 }
    }

    @Test func aRepairedOutageSaysWhatCameBack() throws {
        #expect(
            words(try repair())
                == "Recovered from an outage: re-fetched Mar 1, 2026 to May 28, 2026 for "
                + "Checking, 12 transactions imported.")
        #expect(
            words(try repair(unreachable: "\"2026-03-05\"", imported: 1))
                == "Recovered from an outage: re-fetched Mar 1, 2026 to May 28, 2026 for "
                + "Checking, 1 transaction imported. Rows before Mar 5, 2026 are beyond the "
                + "bank's reach; import them from a QIF or CSV file.")
    }

    @Test(arguments: [
        ("rate_budget", "today's fetch budget is spent"), ("fetch_error", "the fetch failed"),
    ])
    func aRepairThatWaitsSaysWhy(code: String, why: String) throws {
        #expect(
            words(try repair(deferred: "\"\(code)\""))
                == "Checking came back from an outage; re-fetching Mar 1, 2026 to May 28, 2026 "
                + "is postponed (\(why)) and runs on the next sync.")
    }
}
