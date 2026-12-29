import Foundation
import PurserAPI
import Testing

@testable import PurserKit

private let id = "5b0c1f9e-2d0a-4c55-9a71-3f0f6c1e8a01"
private let day = "2026-12-13"

@Suite struct GeneratedClientTests {
    /// A read's path in `openapi.json`, and the typed call that reads it.
    struct Read: CustomTestStringConvertible, Sendable {
        let path: String
        let call: @Sendable (Client) async throws -> Void
        var testDescription: String { path }
    }

    static let reads: [Read] = [
        Read(path: "/accounts") {
            let account = try #require(try await $0.listAccounts().ok.body.json.first)
            // Null in the sparse answer.
            if let balance = account.balance { #expect(Money(balance) != nil) }
        },
        Read(path: "/accounts/{account_id}") {
            _ = try await $0.getAccount(path: .init(accountId: id)).ok.body.json
        },
        Read(path: "/transactions") {
            _ = try await $0.searchTransactions().ok.body.json
        },
        Read(path: "/transactions/{transaction_id}/history") {
            _ = try await $0.transactionHistory(path: .init(transactionId: id)).ok.body.json
        },
        // The chart reads of the server's DESIGN.md.
        Read(path: "/accounts/{account_id}/charts/balance") {
            let chart = try await $0.balanceChart(path: .init(accountId: id)).ok.body.json
            #expect(LedgerDay(chart.today) != nil)
        },
        Read(path: "/charts/net-worth") { _ = try await $0.netWorthChart().ok.body.json },
        Read(path: "/charts/spending") {
            _ = try await $0.spendingChart(query: .init(start: day, end: day)).ok.body.json
        },
        Read(path: "/budgets/{budget_id}/charts/actual") {
            _ = try await $0.budgetChart(path: .init(budgetId: id)).ok.body.json
        },
        // The other reads a page draws a chart from.
        Read(path: "/accounts/{account_id}/balance/history") {
            _ = try await $0.balanceHistory(path: .init(accountId: id)).ok.body.json
        },
        Read(path: "/accounts/{account_id}/balance/series") {
            _ = try await $0.balanceSeries(path: .init(accountId: id)).ok.body.json
        },
        Read(path: "/accounts/{account_id}/equity") {
            _ = try await $0.accountEquity(path: .init(accountId: id)).ok.body.json
        },
        Read(path: "/accounts/{account_id}/payoff") {
            _ = try await $0.getLoanPayoff(path: .init(accountId: id)).ok.body.json
        },
        Read(path: "/budgets/{budget_id}/history") {
            _ = try await $0.budgetHistory(path: .init(budgetId: id)).ok.body.json
        },
        Read(path: "/investments/allocation/history") {
            _ = try await $0.getAllocationHistory().ok.body.json
        },
        Read(path: "/investments/performance") {
            _ = try await $0.investmentPerformance().ok.body.json
        },
        // Its anchors are a union, told apart by their kind.
        Read(path: "/agent-requests/{id}") {
            _ = try await $0.get(path: .init(id: id)).ok.body.json
        },
        Read(path: "/networth/history") { _ = try await $0.netWorthHistory().ok.body.json },
        Read(path: "/networth/series") {
            _ = try await $0.netWorthSeries(query: .init(start: day, end: day)).ok.body.json
        },
    ]

    @Test(arguments: reads) func syntheticAnswersDecode(_ read: Read) async throws {
        let schema = try ServerSchema()
        for fill in [ServerSchema.Fill.full, .sparse, .newer] {
            let body = try schema.answer(read.path, fill)
            let backend = StubBackend { _ in APIAnswer(status: 200, body: body) }
            try await PurserClient(backend).call(read.call)
        }
    }

    /// The server serves the previous release's clients too, so this app meets values it does not
    /// know. They reach a page as they came, and the rest of the answer is there.
    @Test func aNewerServersValuesReachThePage() async throws {
        let schema = try ServerSchema()
        func purser(_ path: String) throws -> PurserClient {
            let body = try schema.answer(path, .newer)
            return PurserClient(StubBackend { _ in APIAnswer(status: 200, body: body) })
        }
        func change(_ path: String, _ key: String) throws -> PurserClient {
            let known = try JSONDecoder().decode(JSONValue.self, from: schema.answer(path, .full))
            let body = try JSONEncoder().encode(known.replacing(key, with: "not_known_yet"))
            return PurserClient(StubBackend { _ in APIAnswer(status: 200, body: body) })
        }

        // An account's type and a transaction's status are plain strings on the server too.
        let account = try #require(
            try await change("/accounts", "type").call { try await $0.listAccounts().ok.body.json }
                .first)
        #expect(account._type == "not_known_yet")
        let row = try #require(
            try await change("/transactions", "status").call {
                try await $0.searchTransactions().ok.body.json
            }.items.first)
        #expect(row.status == "not_known_yet")

        let chart = try await purser("/accounts/{account_id}/charts/balance").call {
            try await $0.balanceChart(path: .init(accountId: id)).ok.body.json
        }
        let marker = try #require(chart.markers.first)
        #expect(marker.kind.value1 == nil)
        #expect(marker.kind.value2 == "not_known_yet")

        let request = try await purser("/agent-requests/{id}").call {
            try await $0.get(path: .init(id: id)).ok.body.json
        }
        let anchor = try #require(request.anchors.first)
        #expect(anchor.value1 == nil)
        #expect(anchor.value2?.value["kind"] as? String == "not_known_yet")
    }

    @Test func aKnownValueIsACaseAndTheStringItCameAs() throws {
        let answer = APIAnswer(status: 200, body: Data(#""net_worth""#.utf8))
        let kind = try answer.decode(Components.Schemas.ChartKind.self)
        #expect(kind.value1 == .netWorth)
        #expect(kind.value2 == "net_worth")
        #expect(try JSONValue(encoding: kind) == "net_worth")
    }

    /// Money is never a binary float. The generated client may have one only in these fields: a
    /// model's confidence, and a match's score.
    @Test func onlyConfidenceAndScoreAreDoubles() throws {
        let folder = ServerSchema.repository.appending(path: "Sources/PurserAPI")
        let source = try String(contentsOf: folder.appending(path: "Types.swift"), encoding: .utf8)
        var schema = ""
        var fields: Set<String> = []
        for line in source.split(separator: "\n") {
            // A schema's own type is indented twice; anything nested in it, further.
            if let type = line.firstMatch(of: #/^ {8}public (?:struct|enum) (\w+)/#) {
                schema = String(type.1)
            }
            guard line.contains("Swift.Double") || line.contains("Swift.Float") else { continue }
            if let field = line.firstMatch(of: #/public var (\w+): /#) {
                fields.insert("\(schema).\(field.1)")
            } else if line.firstMatch(of: #/^ +\w+: Swift\.Double(\? = nil)?,?$/#) == nil,
                line.firstMatch(of: #/^ +Swift\.Double\.self,$/#) == nil
            {
                // Not the initialiser or decoder of a field found above: an array, say.
                fields.insert(line.trimmingCharacters(in: .whitespaces))
            }
        }
        #expect(
            fields == [
                "AskResult.confidence", "AskResult.threshold", "ConfigUpdate.aiMinConfidence",
                "ConfigValues.aiMinConfidence", "MatchOut.score",
            ])
    }
}

extension JSONValue {
    /// The same JSON with another value under every `key`.
    fileprivate func replacing(_ key: String, with value: JSONValue) -> JSONValue {
        switch self {
        case .object(let members):
            .object(
                Dictionary(
                    uniqueKeysWithValues: members.map { name, member in
                        (name, name == key ? value : member.replacing(key, with: value))
                    }))
        case .array(let values): .array(values.map { $0.replacing(key, with: value) })
        default: self
        }
    }
}
