import Foundation
import Testing

@testable import PurserKit

/// The web's `lib/transfers.ts` and `lib/postingAccounts.ts`, and the Linux client's
/// `app/src/search.rs`, with their tests' names.
@Suite struct TransactionFiltersTests {
    private func pairs(_ query: [(String, String)]) -> String {
        query.map { "\($0.0)=\($0.1)" }.joined(separator: "&")
    }

    @Test func theReadIsTheWebs() {
        let filters = TransactionFilters(rows: RegisterFilters(search: " coffee "))
        #expect(
            pairs(filters.query) == "status=pending&status=posted&status=unmatched&q=coffee",
            "every account")
        // An address and the filters it means are the same both ways.
        let link = [
            ("q", "coffee"), ("account", "a1"), ("category", "expenses"), ("payee", "Contoso"),
            ("status", "posted"), ("start", "2026-01-01"), ("end", "2027-01-01"),
            ("needs_review", "true"), ("exclude_account_types", "loan"),
        ]
        let read = TransactionFilters(link: link)
        #expect(pairs(read.link) == pairs(link))
        #expect(read.isNarrowed && !read.cleared.isNarrowed)
        // As the web's page, unlike its register: Posted alone may reach past today.
        #expect(pairs(read.query).contains("end=2027-01-01"))
    }

    @Test func oldLinksOpenTheViewsThatReplacedThem() {
        #expect(TransactionFilters(link: [("status", "expected")]).rows.view == .upcoming)
        #expect(TransactionFilters(link: [("status", "hand_entered")]).rows.view == .notCleared)
        #expect(TransactionFilters(link: [("status", "x"), ("offset", "50")]).isNarrowed == false)
    }

    @Test func postingMembershipPreservesEmptyInclusionAndReviewScope() {
        let filters = TransactionFilters(link: [
            ("q", "coffee"), ("account", "checking"), ("start", "2022-02-09"),
            ("status", "expected"), ("include_accounts", ""), ("exclude_account_types", "loan"),
        ])
        // One blank value counts nothing. Leaving it out would count everything.
        #expect(pairs(filters.accounts.query) == "include_accounts=&exclude_account_types=loan")
        let review = filters.reviewCount
        #expect(
            pairs(review.query.map { ($0.name, $0.value ?? "") })
                == "account=checking&include_accounts=&exclude_account_types=loan"
                + "&status=pending&status=posted&needs_review=true&limit=1")
    }

    @Test func spendingScopeSurvivesChangingStatus() {
        var filters = TransactionFilters(link: [
            ("category", "expenses"), ("start", "2026-12-01"), ("exclude_accounts", "a"),
            ("exclude_accounts", "b"),
        ])
        filters.rows.view = .notCleared
        #expect(
            pairs(filters.query) == "exclude_accounts=a&exclude_accounts=b&status=unmatched"
                + "&start=2026-12-01&category=expenses")
    }

    @Test func aTransferIsMoneyOutOfItsOutgoingAccount() throws {
        let transfer: [String: JSONValue] = [
            "amount": "250.0000", "is_transfer": true, "transfer_account_path": "assets.savings",
        ]
        let row = TransactionFilters().shown(try sampleRow(transfer))
        #expect(row.amount?.string == "-250.0000")
        #expect(RegisterRowWords(row, in: sampleContext()).name == "Transfer to Rainy Day Savings")
        // Any other row is as it was read.
        #expect(try sampleRow(["amount": "250.00"]).acrossAccounts.amount?.string == "250.00")
        // A split's transfer is seen through its own line, which has its sign.
        let line = transfer.merging(["split_account_path": "assets.checking"]) { $1 }
        #expect(try sampleRow(line).acrossAccounts.amount?.string == "250.0000")
        let nothing = transfer.merging(["amount": nil]) { $1 }
        #expect(try sampleRow(nothing).acrossAccounts.amount == nil)
    }

    @Test func accountScopePreservesAnIncomingTransferSign() throws {
        let row = try sampleRow([
            "amount": "14.0000", "is_transfer": true, "transfer_account_path": "assets.other",
        ])
        #expect(TransactionFilters(account: "checking").shown(row).amount == row.amount)
        #expect(TransactionFilters().shown(row).amount?.isNegative == true)
    }

    @Test func whatSomebodyLookedForIsNotWrittenToDisk() throws {
        let filters = TransactionFilters(
            rows: RegisterFilters(
                view: .notCleared, search: "harbor",
                dates: DayRange(start: LedgerDay("2026-01-01")),
                needsReview: true, showsVoided: true),
            account: "a1", category: "expenses.dining", payee: "Birch",
            accounts: AccountFilter(query: [("include_accounts", "")]))
        let route = Route.transactionsMatching(filters)
        let data = try JSONEncoder().encode(route)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("harbor") && !text.contains("Birch") && !text.contains("2026"))
        var kept = filters
        kept.rows.search = ""
        kept.rows.dates = DayRange()
        kept.payee = nil
        #expect(try JSONDecoder().decode(Route.self, from: data) == .transactionsMatching(kept))
        #expect(route.kind == .transactions && route.sidebarRoute == .transactions)
    }

    @Test func anAgentIsToldTheWebsFilters() {
        let filters = TransactionFilters(link: [
            ("q", "coffee"), ("needs_review", "true"), ("include_voided", "true"),
            ("exclude_accounts", "a"), ("exclude_accounts", "b"),
        ])
        #expect(
            filters.described(order: RegisterOrder(.payee, ascending: true)) == [
                "status": "all", "q": "coffee", "needs_review": true,
                "exclude_accounts": ["a", "b"], "sort": "payee", "direction": "asc",
            ])
    }
}

@Suite struct TransactionRouteTests {
    @Test func aSavedQuestionOpensTheListItWasAbout() {
        let filters = TransactionFilters(link: [
            ("q", "coffee"), ("needs_review", "true"), ("exclude_accounts", "a"),
            ("exclude_accounts", "b"),
        ])
        let described = filters.described(order: RegisterOrder())
        #expect(
            Route(webPath: "/transactions", query: Route.query(described))
                == .transactionsMatching(filters))
        #expect(Route(webPath: "/transactions") == .transactions)
        #expect(
            Route(webPath: "/selection", query: Route.query(["id": ["b", "a"]]))
                == .selection(TransactionSelection(ids: ["b", "a"])))
        #expect(Route(webPath: "/budgets?month=2026-12") == .budgets)
    }

    @Test func noFilterIsThePageItself() {
        #expect(Route.transactions(matching: TransactionFilters()) == .transactions)
        let coffee = Route.transactions(
            matching: TransactionFilters(rows: RegisterFilters(search: "coffee")))
        #expect(coffee.search == "coffee" && Route.bills.search.isEmpty)
    }
}

/// The Linux client's `app/src/pages/selection` and the web's `Selection.tsx`.
@Suite struct TransactionSelectionTests {
    @Test func preservesOrderEncodesIdsAndFollowsReplacements() throws {
        let link = [("id", "c"), ("id", "a"), ("id", "c"), ("id", "b"), ("note", "Look: Birch")]
        let selection = TransactionSelection(link: link)
        #expect(selection.ids == ["c", "a", "b"] && selection.note == "Look: Birch")
        #expect(
            selection.requests.map(\.query) == [
                ["c", "a", "b"].map { .init(name: "id", value: $0) }
            ])
        #expect(selection.following(["a": "z"]).ids == ["c", "z", "b"])
        #expect(TransactionSelection(ids: []).requests.isEmpty)
        // The note may name somebody.
        let data = try JSONEncoder().encode(Route.selection(selection))
        #expect(!String(decoding: data, as: UTF8.self).contains("Birch"))
        #expect(
            try JSONDecoder().decode(Route.self, from: data)
                == .selection(TransactionSelection(ids: ["c", "a", "b"])))
    }

    @Test func moreThanFiftyAreReadInParts() {
        let ids = (0..<120).map { "t\($0)" }
        let requests = TransactionSelection(ids: ids).requests
        #expect(requests.map(\.query.count) == [50, 50, 20])
        #expect(requests.flatMap { $0.query.compactMap(\.value) } == ids)
    }

    @Test func aStartPageCanNameRows() {
        #expect(
            StartPage("selection:a,b")
                == .page(.selection(TransactionSelection(ids: ["a", "b"]))))
    }
}
