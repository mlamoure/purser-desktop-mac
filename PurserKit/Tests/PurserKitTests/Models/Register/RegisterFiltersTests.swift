import Testing

@testable import PurserKit

@Suite struct RegisterFiltersTests {
    private let today = LedgerDay("2026-12-13")!

    private func sent(_ filters: RegisterFilters, _ name: String) -> [String] {
        filters.query(account: "a1", today: today).filter { $0.0 == name }.map(\.1)
    }

    @Test func viewsSendTheWebsStatuses() {
        #expect(sent(RegisterFilters(), "status") == ["pending", "posted", "unmatched"])
        #expect(sent(RegisterFilters(view: .notCleared), "status") == ["unmatched"])
        #expect(sent(RegisterFilters(view: .upcoming), "status") == ["upcoming"])
        #expect(sent(RegisterFilters(), "account") == ["a1"])
        #expect(sent(RegisterFilters(), "end").isEmpty)
    }

    @Test func pendingAndPostedStopAtToday() {
        var filters = RegisterFilters(status: .posted)
        #expect(sent(filters, "status") == ["posted"])
        #expect(sent(filters, "end") == ["2026-12-13"])
        filters.dates.end = LedgerDay("2026-11-01")
        #expect(sent(filters, "end") == ["2026-11-01"])
        filters.dates.end = LedgerDay("2027-01-01")
        #expect(sent(filters, "end") == ["2026-12-13"])
        // All Activity keeps an end past today, and another view has no status of its own.
        filters.status = nil
        #expect(sent(filters, "end") == ["2027-01-01"])
        filters.status = .posted
        filters.view = .upcoming
        #expect(sent(filters, "end") == ["2027-01-01"])
    }

    @Test func filtersTravel() {
        let filters = RegisterFilters(
            search: " coffee ", dates: DayRange(start: LedgerDay("2026-12-01")),
            needsReview: true, showsVoided: true)
        #expect(sent(filters, "q") == ["coffee"])
        #expect(sent(filters, "needs_review") == ["true"])
        #expect(sent(filters, "include_voided") == ["true"])
        #expect(sent(filters, "start") == ["2026-12-01"])
        #expect(filters.isNarrowed)
        #expect(!RegisterFilters().isNarrowed)
        #expect(!RegisterFilters(search: "  ").isNarrowed)
    }

    @Test func theFirstClickReadsAsAPersonExpects() {
        let up = RegisterOrder.Key.allCases.filter(\.sortsUpFirst)
        #expect(up == [.payee, .category, .cleared])
        #expect(RegisterOrder().query.isEmpty)
        #expect(RegisterOrder(.payee, ascending: true).query.map(\.1) == ["payee", "asc"])
        #expect(RegisterOrder(.date, ascending: true).query.map(\.1) == ["date", "asc"])
        #expect(RegisterOrder(.date, ascending: true).showsBalances)
        #expect(!RegisterOrder(.amount).showsBalances)
    }

    @Test func emptyListsSayWhy() {
        let notCleared = RegisterFilters(view: .notCleared)
        #expect(
            notCleared.emptyWords(hasFeed: true)
                == "Nothing is waiting for the bank on this account.")
        #expect(notCleared.emptyWords(hasFeed: false) == "Everything on this account is cleared.")
        #expect(
            RegisterFilters(view: .upcoming).emptyWords(hasFeed: true)
                == "Nothing is planned on this account.")
        #expect(
            RegisterFilters(view: .upcoming, search: "x").emptyWords(hasFeed: true)
                == "No transactions match.")
        for view in RegisterView.allCases { #expect(!view.help(hasFeed: false).contains("bank")) }
    }
}
