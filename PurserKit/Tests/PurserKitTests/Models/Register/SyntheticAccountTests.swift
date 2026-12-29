import Foundation
import Testing

@testable import PurserKit

/// The account page's models over the recorded answers of the synthetic server.
///
/// One household serves every test, so a test that changes a row changes it back.
@Suite(.serialized) struct SyntheticAccountTests {
    private static let household = Task.detached { SyntheticBackend(rows: 400) }
    private let client: PurserClient

    init() async { client = PurserClient(await Self.household.value) }

    private func fed() async throws -> RegisterAccount {
        let accounts = try await client.get(
            .get("/accounts"), as: [JSONValue].self
        ).filter { $0["feed_provider"] == "simplefin" }
        let id = try #require(accounts.first?["id"]?.stringValue)
        return try await client.get(.get("/accounts/\(id)"), as: RegisterAccount.self)
    }

    private func rows(_ filters: RegisterFilters) async throws -> RegisterPage {
        let id = try await fed().id
        return try await client.get(
            .get(
                "/transactions",
                query: filters.query(account: id, today: nil) + [("limit", "200")]),
            as: RegisterPage.self)
    }

    @Test func everyAccountHasItsPage() async throws {
        for account in try await client.get(.get("/accounts"), as: [JSONValue].self) {
            let id = try #require(account["id"]?.stringValue)
            let detail = try await client.get(.get("/accounts/\(id)"), as: RegisterAccount.self)
            #expect(detail.id == id && detail.path == account["path"]?.stringValue)
        }
    }

    @Test func theBankFedAccountIsCompared() async throws {
        let account = try await fed()
        #expect(account.comparesBalances)
        let summary = BalanceSummary(
            account, values: sampleValues, today: LedgerDay("2026-12-26"))
        #expect(summary.verdict == .notCleared("7 not cleared · -$1,470.00"))
        #expect(summary.online?.balance == "$14,777.49")
    }

    @Test func eachViewHasItsRows() async throws {
        let notCleared = try await rows(RegisterFilters(view: .notCleared))
        #expect(notCleared.items.count == 7)
        #expect(notCleared.items.count { $0.clearingStatus == "not_cleared" } == 6)
        let ahead = try await rows(RegisterFilters(view: .upcoming))
        #expect(ahead.items.map(\.status) == Array(repeating: "expected", count: 4))
        #expect(ahead.items.allSatisfy { $0.schedule != nil })
        #expect(try await rows(RegisterFilters(needsReview: true)).items.count == 4)
        let all = try await rows(RegisterFilters())
        let voided = try await rows(RegisterFilters(showsVoided: true))
        #expect(voided.items.count == all.items.count + 1)
        #expect(voided.items.contains { $0.void != nil })
        #expect(try await rows(RegisterFilters(search: "cofee")).didYouMean == "coffee")
        #expect(all.items.contains { !$0.splitBrief.isEmpty })
    }

    @Test func aMarkIsTakenBackExactly() async throws {
        // Recorded from the server: the row before it was marked, and after the mark was taken away.
        let marks = try Coding.decoder.decode(
            JSONValue.self, from: SyntheticBackend.fixture("Account/marks"))
        let steps = marks["steps"]?.elements ?? []
        #expect(!steps.isEmpty)
        for step in steps {
            #expect(step["before"] != step["marked"])
            #expect(step["before"] == step["after"])
            #expect(step["before"]?["status"] == "posted")
        }
    }

    @Test func aRowTheServerDoesNotMarkIsRefusedInItsWords() async throws {
        let account = try await fed()
        let items = try await rows(RegisterFilters(view: .notCleared)).items
        let manual = try #require(items.first { $0.status == "pending" })
        await #expect(throws: PurserError.self) {
            try await client.write(
                ClearedMark.request(manual.id, account: account.id, cleared: true))
        }
        let posted = try #require(items.first { $0.status == "posted" })
        let marked = try await client.write(
            ClearedMark.request(posted.id, account: account.id, cleared: true)
        ).decode(RegisterTransaction.self)
        #expect(marked.clearingMarked)
        #expect(try await rows(RegisterFilters(view: .notCleared)).items.count == 6)
    }

    @Test func everyRecordedHistoryReads() async throws {
        let histories = try Coding.decoder.decode(
            [String: TransactionHistory].self, from: SyntheticBackend.fixture("Account/history"))
        let origins = Set(histories.values.map { $0.origin(sampleValues).kind })
        #expect(origins.isSuperset(of: [.person, .bank, .purser]))
    }

    @Test func theChartsOccurrencesHaveTheirDetails() async throws {
        let id = try await fed().id
        let items = try await client.get(
            .get("/accounts/\(id)/charts/balance", query: [("forecast", "365")]),
            as: EstimateDetails.self
        ).items(sampleValues)
        #expect(items.contains { $0.slot != nil } && items.contains { $0.slot == nil })
        #expect(items.allSatisfy { !$0.evidence.isEmpty })
    }
}
