import Foundation
import Testing

@testable import PurserKit

/// The synthetic server against the answers of the real one, which `record_account_options.py`
/// recorded with these same bodies.
@MainActor @Suite(.serialized) struct SyntheticAccountOptionsTests {
    private let household = SyntheticBackend(rows: 60)

    private func recorded(_ name: String) throws -> JSONValue {
        try Coding.decoder.decode(
            JSONValue.self, from: SyntheticBackend.fixture("AccountOptions/\(name)"))
    }

    private func replay(_ step: JSONValue) async throws -> (status: Int, answer: JSONValue) {
        let method = try #require(step["method"]?.stringValue)
        let path = try #require(step["path"]?.stringValue)
        let body = step["body"] ?? .null
        let request =
            body == .null
            ? APIRequest(method: method, path: path) : .json(method, path, body)
        let answer = try await household.send(request)
        return (answer.status, try Coding.decoder.decode(JSONValue.self, from: answer.body))
    }

    private func read(_ path: String) async throws -> JSONValue {
        let answer = try await household.send(.get(path))
        return try Coding.decoder.decode(JSONValue.self, from: answer.body)
    }

    private func status(_ step: JSONValue) -> JSONValue? { step["status"] }

    @Test func reconcilesAddUpAsTheServersDo() async throws {
        guard case .object(let accounts) = try recorded("reconcile") else {
            Issue.record("no recording")
            return
        }
        for (path, recording) in accounts {
            let id = try #require(recording["list"]?["account_id"]?.stringValue)
            #expect(try await read("/accounts/\(id)/not-cleared") == recording["list"], "\(path)")
            let steps = recording["asks"]!.elements + (recording["done"]?.elements ?? [])
            for step in steps {
                let (status, answer) = try await replay(step)
                #expect(step["status"] == .count(status), "\(path): \(step["body"] ?? .null)")
                let expected = try #require(step["answer"])
                if status == 422 {
                    #expect(answer == expected)
                    continue
                }
                for key in [
                    "as_of", "cleared_balance", "included_total", "included_count",
                    "ledger_balance", "target_balance", "statement_balance", "adjustment",
                    "rows_cleared", "category",
                ] {
                    #expect(answer[key] == expected[key], "\(path): \(key)")
                }
                if let after = step["after"] {
                    #expect(
                        try await read("/accounts/\(id)")["last_reconciled_on"]
                            == after["last_reconciled_on"])
                }
            }
        }
    }

    @Test func cashIsReconciledAsTheServerDoes() async throws {
        for step in try recorded("cash").elements {
            let (_, answer) = try await replay(step)
            for key in ["ledger_balance", "target_balance", "adjustment", "category"] {
                #expect(answer[key] == step["answer"]?[key], "\(key)")
            }
        }
    }

    /// Every body that a sheet sends, and what the server changed for it.
    @Test func settingsChangeWhatTheServerChanged() async throws {
        for step in try recorded("settings").elements {
            let id = try #require(step["path"]?.stringValue?.split(separator: "/").last)
            // The recorded card and the brokerage without a feed answer for others here.
            guard step["status"] == 200, try await read("/accounts/\(id)")["id"] != nil else {
                continue
            }
            let (status, answer) = try await replay(step)
            #expect(status == 200)
            guard case .object(let changed)? = step["changed"] else { continue }
            for (key, value) in changed where key != "hidden_at" {
                #expect(answer[key] == value, "\(step["body"] ?? .null): \(key)")
            }
        }
    }

    @Test func aTakenPathIsRefusedInTheServersWords() async throws {
        let step = try #require(try recorded("settings").elements.first { $0["status"] == 409 })
        let (status, answer) = try await replay(step)
        #expect(status == 409 && answer == step["answer"])
    }

    @Test func holdingsWithoutAFeedStayWhereTheyAre() async throws {
        let step = try #require(
            try recorded("settings").elements.first {
                $0["body"] == ["holdings_source": "feed"]
            })
        let (status, answer) = try await replay(step)
        #expect(status == 422 && answer == step["answer"])
    }

    @Test func closingAndReopeningLeaveWhatTheServersDo() async throws {
        for step in try #require(try recorded("endings")["steps"]).elements {
            let id = try #require(step["before"]?["id"]?.stringValue)
            guard (try await read("/accounts/\(id)"))["id"] != nil else { continue }
            let (status, answer) = try await replay(step)
            #expect(step["status"] == .count(status), "\(step["path"] ?? .null)")
            if status == 200 {
                #expect(answer["balance"] == step["after"]?["balance"])
                #expect((answer["closed_at"] == .null) == (step["after"]?["closed_at"] == .null))
            } else if step["answer"] != .null {
                #expect(answer == step["answer"])
            }
        }
    }

    @Test func aStartingBalanceIsSetOnce() async throws {
        for step in try recorded("starting").elements {
            #expect(try await replay(step).answer == step["answer"])
        }
    }

    /// Hiding sends what unhiding takes back: a proof for the server's undo.
    @Test func hidingIsReversedExactly() async throws {
        let id = "76b78f99-bc80-4daa-b39e-65463129520e"
        let writer = OptionSamples.writer(household, id)
        let before = try await read("/accounts/\(id)")
        func isListed(_ query: String) async throws -> Bool {
            let answer = try await household.send(
                .get("/accounts", query: query.isEmpty ? [] : [(query, "true")]))
            return try Coding.decoder.decode(JSONValue.self, from: answer.body).elements.contains {
                $0["id"]?.stringValue == id
            }
        }
        try await writer.setHidden(true)
        #expect(try await writer.settings().isHidden)
        let isShown = try await isListed("")
        let isKept = try await isListed("include_hidden")
        #expect(!isShown && isKept)
        try await writer.setHidden(false)
        #expect(try await read("/accounts/\(id)") == before)
        #expect(try await isListed(""))
        // The server recorded the same: nothing but the mark changes, and it goes.
        let steps = try recorded("settings").elements.filter { $0["body"]?["hidden"] != nil }
        #expect(steps.count == 2)
        #expect(steps.last?["changed"] == ["hidden_at": .null])
        guard case .object(let hidden)? = steps.first?["changed"] else { return }
        #expect(Array(hidden.keys) == ["hidden_at"])
    }

    @Test func theAssetOfALoanIsOfferedThoughItIsClosed() async throws {
        let writer = OptionSamples.writer(household, "954e3624-86ac-4b28-8f43-6a2f1f435151")
        let loan = try await writer.settings()
        let home = try #require(loan.securedBy)
        #expect(try await writer.assets(for: loan).map(\.name) == ["Home"])
        let asset = OptionSamples.writer(household, home)
        try await asset.setHidden(true)
        #expect(try await writer.assets(for: loan).map(\.id) == [home])
        try await asset.close(category: "expenses.adjustments")
        #expect(try await writer.assets(for: loan).map(\.id) == [home])
        var free = AccountDraft(loan)
        free.securedBy = nil
        try await writer.save(free)
        #expect(try await writer.assets(for: writer.settings()).isEmpty)
    }

    @Test func aStartingBalanceIsPreviewedFirst() async throws {
        let id = "3b757044-261b-4b31-80ae-4b4b14405c46"
        let writer = OptionSamples.writer(household, id)
        let values = OptionSamples.values
        let start = StartingBalance(try await writer.settings(), writer: writer)
        start.ask()
        await eventually("the preview") { start.canSave }
        #expect(
            start.words(values)
                == "The bank reported $14,777.49 on Dec 26, 2026. The starting balance on "
                + "Sep 22, 2026 would be $912.90.")
        #expect(
            try await start.save(values) == "Starting balance set: $912.90 on Sep 22, 2026.")
        start.ask()
        await eventually("the answer") { start.preview != nil }
        #expect(!start.canSave)
        #expect(start.words(values)?.hasSuffix("on Sep 22, 2026 is $912.90 already.") == true)
        start.again = true
        await eventually("the preview") { start.canSave }
        #expect(start.words(values)?.hasSuffix("The starting balance would be $912.90.") == true)
    }
}
