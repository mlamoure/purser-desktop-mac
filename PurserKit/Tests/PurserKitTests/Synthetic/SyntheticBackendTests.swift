import Foundation
import PurserAPI
import Testing

@testable import PurserKit

@Suite struct SyntheticBackendTests {
    let backend = SyntheticBackend(rows: 400)
    var purser: PurserClient { PurserClient(backend) }

    @Test func theFixturesDecodeAsTheServersTypes() async throws {
        let accounts = try await purser.call {
            try await $0.listAccounts(query: .init(includeBalances: true)).ok.body.json
        }
        #expect(accounts.count == 9)
        #expect(accounts.allSatisfy { $0.balance != nil })
        _ = try await purser.call { try await $0.listCategories().ok.body.json }
        _ = try await purser.call { try await $0.attentionSummary().ok.body.json }
        _ = try await purser.call { try await $0.netWorthChart().ok.body.json }
        _ = try await purser.call {
            try await $0.spendingChart(query: .init(start: "2026-12-01", end: "2026-12-26")).ok
                .body.json
        }
        _ = try await purser.call {
            try await $0.budgetChart(path: .init(budgetId: "any")).ok.body.json
        }
        for path in ["/auth/me", "/clock", "/connections", "/connections/inventory"] {
            _ = try await purser.get(.get(path), as: JSONValue.self)
        }
    }

    @Test func everyAccountsBalanceChartIsItsOwn() async throws {
        for account in try await accounts() {
            let chart = try await purser.call {
                try await $0.balanceChart(path: .init(accountId: account.id)).ok.body.json
            }
            #expect(chart.accountId == account.id)
            #expect(!chart.points.isEmpty)
        }
    }

    @Test func balancesComeOnlyWhenAsked() async throws {
        let without = try await purser.call { try await $0.listAccounts().ok.body.json }
        #expect(without.allSatisfy { $0.balance == nil })
    }

    // MARK: The register

    @Test func theNewestPostedRowEndsAtTheAccountsBalance() async throws {
        let account = try await largest()
        let page = try await rows(["account": account.id, "limit": "10"], uncleared: true)
        #expect(page.total == 400)
        #expect(page.items.prefix(7).allSatisfy { $0.status == "expected" && $0.balance == nil })
        #expect(page.items[7].status == "posted")
        #expect(page.items[7].balance == account.balance)
    }

    @Test func eachBalanceFollowsFromTheRowBefore() async throws {
        let account = try await largest()
        let items = try await rows(["account": account.id, "limit": "200"]).items
        for (newer, older) in zip(items, items.dropFirst()) {
            let after = try #require(newer.balance.flatMap { Money($0) }).decimal
            let before = try #require(older.balance.flatMap { Money($0) }).decimal
            let amount = try #require(newer.amount.flatMap { Money($0) }).decimal
            #expect(after == before + amount)
        }
    }

    @Test func pagesByCursorAndByOffsetAreTheSameRows() async throws {
        let first = try await rows(["limit": "50"])
        #expect(first.hasMore)
        let cursor = try #require(first.nextCursor)
        let byCursor = try await rows(["limit": "50", "after": cursor])
        let byOffset = try await rows(["limit": "50", "offset": "50"])
        #expect(byCursor.items.map(\.id) == byOffset.items.map(\.id))
        #expect(byCursor.total == nil)
        #expect(byOffset.total == first.total)
    }

    @Test(arguments: ["amount", "payee", "category", "cleared"])
    func anotherOrderHasNoCursor(sort: String) async throws {
        #expect(try await rows(["sort": sort]).nextCursor == nil)
    }

    @Test func theServerSortsInEitherDirection() async throws {
        for direction in ["asc", "desc"] {
            let items = try await rows(["sort": "amount", "direction": direction, "limit": "200"])
                .items
            let amounts = items.compactMap { $0.amount.flatMap { Money($0) } }
            #expect(amounts == amounts.sorted { direction == "asc" ? $0 < $1 : $0 > $1 })
        }
        let uncleared = try await rows(["sort": "cleared", "direction": "asc"], uncleared: true)
        #expect(uncleared.items[0].status == "expected")
    }

    @Test func aSearchAndACategoryNarrowTheRows() async throws {
        let fuel = try await rows(["q": "fabrikam"])
        #expect(!fuel.items.isEmpty && fuel.items.allSatisfy { $0.payee == "Fabrikam Fuel" })
        let food = try await rows(["category": "expenses.food"])
        #expect(food.items.allSatisfy { $0.categoryPath?.hasPrefix("expenses.food.") == true })
    }

    @Test func anAccountMatchesEachInclusionAndNoExclusion() async throws {
        let card = try await rows(["include_account_types": "credit_card"])
        #expect(!card.items.isEmpty)
        #expect(card.items.allSatisfy { $0.accountPath == "liabilities.card" })
        let none = ["include_account_types": "credit_card", "exclude_account_types": "credit_card"]
        #expect(try await rows(none).items.isEmpty)
        // One empty value counts nothing.
        #expect(try await rows(["include_accounts": ""]).items.isEmpty)
    }

    @Test func aFilterItDoesNotKnowIsRefusedByName() async throws {
        await #expect(
            throws: PurserError.refused(
                status: 501, code: nil,
                message: "Synthetic data does not filter by schedule_id.",
                retryAfter: nil)
        ) { try await rows(["schedule_id": "s1"]) }
    }

    @Test func aSelectionsTotalIsTheSumOfItsRows() async throws {
        let items = try await rows(["limit": "3"]).items
        let totals = try await purser.write(
            .json(
                "POST", "/transactions/selection/totals",
                ["transaction_ids": .array(items.map { .string($0.id) })])
        ).decode(JSONValue.self)
        let sum = items.compactMap { $0.amount.flatMap { Money($0)?.decimal } }.reduce(0, +)
        #expect(totals["count"] == 3)
        #expect(
            totals["totals"]?.elements.first?["total"]?.stringValue.flatMap { Money($0)?.decimal }
                == sum)
    }

    @Test func payeesOfAnAccountComeWithTheirCategory() async throws {
        let account = try await largest()
        let found = try await purser.get(
            .get("/payees", query: [("q", "gro"), ("account", account.id)]), as: JSONValue.self)
        #expect(found["items"]?.elements.first?["payee"] == "Northwind Grocers")
        #expect(found["items"]?.elements.first?["category"] == "expenses.food.groceries")
        let anywhere = try await purser.get(.get("/payees"), as: JSONValue.self)
        #expect(anywhere["items"]?.elements.count == 8)
        #expect(anywhere["items"]?.elements.allSatisfy { $0["category"] == .null } == true)
    }

    @Test func everyRunHasTheSameRows() async throws {
        let again = SyntheticBackend(rows: 400)
        let request = APIRequest.get("/transactions", query: [("limit", "200")])
        #expect(try await backend.send(request).body == again.send(request).body)
        #expect(try await backend.send(request).etag == again.send(request).etag)
    }

    @Test func aChangeMovesTheBalancesAfterIt() async throws {
        let account = try await largest()
        let before = try await rows(["account": account.id, "limit": "3"]).items
        backend.register.change { rows in
            let place = rows.firstIndex { $0.id == before[0].id }!
            rows[place].amount += 10_000
        }
        let after = try await rows(["account": account.id, "limit": "3"]).items
        #expect(after[0].balance == before[0].balance)
        #expect(
            after[1].balance.flatMap { Money($0)?.decimal }
                == before[1].balance.flatMap { Money($0) }.map { $0.decimal - 1 })
    }

    // MARK: Pages add their own

    @Test func aPageCanAnswerAPathAndReplaceOne() async throws {
        backend.answer("/example/{id}/lines") { request in
            .synthetic(Data(#"{"path":"\#(request.path)"}"#.utf8))
        }
        let added = try await purser.get(.get("/example/7/lines"), as: JSONValue.self)
        #expect(added["path"] == "/example/7/lines")
        backend.answer("/clock") { _ in try .synthetic(["ledger_today": "2030-01-01"]) }
        let clock = try await purser.get(.get("/clock"), as: JSONValue.self)
        #expect(clock["ledger_today"] == "2030-01-01")
    }

    @Test func whatNothingAnswersIsRefusedByName() async throws {
        for request in [APIRequest.get("/unknown"), .json("DELETE", "/clock", [:])] {
            let answer = try await backend.send(request)
            #expect(answer.status == 501)
            #expect(String(decoding: answer.body, as: UTF8.self).contains(request.path))
        }
    }

    @Test func fiftyThousandRowsAreReadAtOnce() async throws {
        let large = PurserClient(SyntheticBackend())
        let page = try await large.get(
            .get(
                "/transactions", query: [("sort", "payee"), ("offset", "49000"), ("limit", "200")]),
            as: Components.Schemas.SearchPage.self)
        #expect(page.items.count == 200)
        #expect((page.total ?? 0) > 50_000)
    }

    // MARK: Helpers

    private func rows(
        _ query: [String: String], uncleared: Bool = false
    ) async throws -> Components.Schemas.SearchPage {
        var items = query.map { ($0.key, $0.value) }
        if uncleared { items += ["pending", "posted", "expected"].map { ("status", $0) } }
        return try await purser.get(
            .get("/transactions", query: items), as: Components.Schemas.SearchPage.self)
    }

    private func accounts() async throws -> [Components.Schemas.AccountOut] {
        try await purser.call {
            try await $0.listAccounts(query: .init(includeBalances: true)).ok.body.json
        }
    }

    private func largest() async throws -> Components.Schemas.AccountOut {
        try #require(try await accounts().first { $0.path == SyntheticRegister.largest })
    }
}
