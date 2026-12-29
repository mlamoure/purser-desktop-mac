import Foundation
import Testing

@testable import PurserKit

@Suite struct RouteTests {
    @Test func startPages() {
        #expect(StartPage("bills") == .page(.bills))
        #expect(StartPage("bills?edit=s1") == .page(.editSchedule("s1")))
        #expect(StartPage("nowhere?edit=s1") == nil)
        for route in Route.pages { #expect(StartPage(route.kind.rawValue) == .page(route)) }
        #expect(StartPage("account:Everyday Checking") == .account(named: "Everyday Checking"))
        #expect(
            StartPage("account:Savings:t1") == .account(named: "Savings", transaction: "t1"))
        #expect(
            StartPage("holding:Index Brokerage:VTI")
                == .holding(accountNamed: "Index Brokerage", symbol: "VTI"))
        for name in ["", "account", "account:", "holding:X", "missing-page"] {
            #expect(StartPage(name) == nil, "\(name)")
        }
    }

    @Test func anAccountIsFoundOnceTheAccountsAreRead() {
        let start = StartPage("account:Savings")
        #expect(start?.route(among: []) == nil)
        let accounts = [AccountSummary(id: "s", name: "Savings", type: "savings", balance: nil)]
        #expect(start?.route(among: accounts) == .account("s", transaction: nil))
        #expect(
            StartPage("account:Savings:t")?.route(among: accounts)
                == .account("s", transaction: "t"))
        #expect(
            StartPage("holding:Savings:VTI")?.route(among: accounts)
                == .holding(account: "s", symbol: "VTI"))
    }

    @Test func aRouteMarksItsRowInTheSidebar() {
        #expect(
            Route.account("a", transaction: "t").sidebarRoute == .account("a", transaction: nil))
        #expect(Route.holding(account: "a", symbol: "VTI").sidebarRoute == .investments)
        #expect(Route.spending.sidebarRoute == .spending)
        #expect(
            Route.register("a", RegisterFilters(), forecast: 30).sidebarRoute
                == .account("a", transaction: nil))
        #expect(Route.editSchedule("s").sidebarRoute == .bills)
        #expect(Route.schedule("s", occurrence: nil).sidebarRoute == .bills)
        #expect(Route.transactionsSearch("x").sidebarRoute == .transactions)
    }

    /// What each page opens at, as the web app's address has it.
    @Test func aRouteIsAnAddressOfTheWebsAndBack() throws {
        var filters = RegisterFilters()
        filters.needsReview = true
        var dated = RegisterFilters()
        dated.status = .pending
        dated.search = "café & co+1"
        dated.dates = DayRange(start: LedgerDay("2026-12-01"), end: LedgerDay("2026-12-31"))
        dated.showsVoided = true
        var waiting = RegisterFilters()
        waiting.view = .notCleared
        let addresses: [(Route, String)] = [
            (.editSchedule("s-1"), "/schedules?edit=s-1"),
            (.schedule("s-1", occurrence: nil), "/schedules?schedule=s-1"),
            (
                .schedule("s-1", occurrence: "2026-12-28"),
                "/schedules?schedule=s-1&occurrence=2026-12-28"
            ),
            (.account("a", transaction: "t"), "/accounts/a?transaction=t"),
            (.register("a", RegisterFilters(), forecast: 30), "/accounts/a?forecast=30"),
            (.register("a", RegisterFilters(), forecast: 0), "/accounts/a?forecast=off"),
            (.register("a", filters), "/accounts/a?needs_review=true"),
            (.register("a", waiting), "/accounts/a?status=unmatched"),
            (
                .register("a", dated),
                "/accounts/a?status=pending&include_voided=true&q=caf%C3%A9%20%26%20co%2B1"
                    + "&start=2026-12-01&end=2026-12-31"
            ),
            (.transactionsSearch("a+b c"), "/transactions?q=a%2Bb%20c"),
            (
                .attentionItem(type: "late_bills", item: "x"),
                "/needs-attention?type=late_bills&card=x"
            ),
        ]
        for (route, address) in addresses {
            #expect(route.webPath == address)
            #expect(Route(webPath: address) == route, "\(address)")
            // The server refuses a query in a request's own page.
            #expect(!route.webPage.contains("?") && Route(webPath: route.webPage) != nil)
        }
    }

    @Test func anAddressOfTheWebsIsReadWithWhatThisAppKnowsOfIt() {
        var found = RegisterFilters()
        found.search = "water bill"
        #expect(
            Route(webPath: "/transactions?q=water+bill&account=a")
                == .transactionsMatching(TransactionFilters(rows: found, account: "a")))
        #expect(
            Route(webPath: "/accounts/a?tab=2&forecast=7") == .account("a", transaction: nil))
        #expect(Route(webPath: "/schedules?edit=") == .bills)
        #expect(Route(webPath: "/budgets?month=2026-12") == .budgets)
        let link = BudgetLink(budget: "b1", period: .init("2026-12"))
        #expect(Route(webPath: "/budgets?budget_id=b1&period=2026-12") == .budget(link))
        #expect(
            Route(webPath: "/budgets?period=2026") == .budget(BudgetLink(period: .init("2026"))))
        #expect(Route.budget(link).sidebarRoute == .budgets)
        #expect(Route(webPath: "/settings?tab=rules") == nil)
    }

    @Test func aSearchedTextAndItsDatesStayOffTheDisk() {
        var filters = RegisterFilters()
        filters.needsReview = true
        let kept = Route.register("a", filters, forecast: 30)
        filters.search = "secret"
        filters.dates.start = LedgerDay("2026-12-01")
        #expect(Route.register("a", filters, forecast: 30).restorable == kept)
        #expect(Route.transactionsSearch("secret").restorable == .transactions)
        #expect(Route.transactionsSearch("secret").search == "secret")
        #expect(Route.editSchedule("s").restorable == .editSchedule("s"))
    }

    @Test func aRouteOutlivesARelaunch() throws {
        let routes =
            Route.pages + [
                .account("a", transaction: nil), .account("a", transaction: "t"),
                .holding(account: "a", symbol: "BRK.B"),
                .attentionItem(type: "late_bills", item: "row"),
                .attentionItem(type: "late_bills", item: nil),
                .register("a", RegisterFilters(), forecast: 30), .schedule("s", occurrence: nil),
                .schedule("s", occurrence: "2026-12-28"), .editSchedule("s"),
            ]
        let data = try JSONEncoder().encode(routes)
        #expect(try JSONDecoder().decode([Route].self, from: data) == routes)
    }
}

/// The Linux client's `shell/history.rs` rules.
@Suite struct HistoryTests {
    @Test func backAndForwardRetraceTheWay() {
        var history = History(1)
        #expect(!history.goBack() && !history.goForward())
        history.go(2)
        history.go(3)
        #expect(history.nearest == [2] && history.distant == [1])
        history.goBack()
        #expect(history.current == 2 && history.back == [1] && history.forward == [3])
        #expect(history.nearest == [1, 3] && history.distant.isEmpty)
        history.goBack()
        #expect(history.current == 1 && history.forward == [2, 3] && history.distant == [3])
        history.goForward()
        #expect(history.current == 2)
        // Somewhere new: what was ahead is gone.
        history.go(9)
        #expect(history.back == [1, 2] && history.forward.isEmpty)
    }

    @Test func itKeepsTheLastFifty() {
        var history = History(0)
        for place in 1...80 { history.go(place) }
        #expect(history.back == Array(30...79))
        let restored = History(0, back: Array(1...80), forward: Array(1...80))
        #expect(restored.back.last == 80 && restored.back.count == 50)
        #expect(restored.forward == Array(1...50))
    }
}
