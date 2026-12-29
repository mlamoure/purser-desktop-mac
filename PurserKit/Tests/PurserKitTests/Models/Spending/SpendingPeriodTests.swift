import Testing

@testable import PurserKit

/// The web's `periods.test.ts` and the Linux client's tests of `period.rs`, by name.
@Suite struct SpendingPeriodTests {
    private let today = day("2026-11-17")
    private let values = Sample.values

    private static func day(_ iso: String) -> LedgerDay { LedgerDay(iso)! }

    private func at(_ address: String, _ today: String = "2026-11-17") -> SpendingRange {
        period(address).range(today: Self.day(today))
    }

    private func period(_ address: String) -> SpendingPeriod {
        let route = Route(webPath: "/spending?\(address)")
        if case .spendingMatching(let query)? = route { return query.period }
        return .thisMonth
    }

    private func days(_ range: SpendingRange) -> [String] {
        [range.start.iso, range.end.iso, range.previous?.lowerBound.iso ?? "-"]
            + [range.previous?.upperBound.iso ?? "-"]
    }

    private func custom(_ start: String, _ end: String) -> SpendingPeriod {
        .custom(Self.day(start), Self.day(end))
    }

    // MARK: resolvePeriod

    @Test func isThisMonthToDateByDefaultAgainstTheSameDaysOfLastMonth() {
        #expect(period("") == .thisMonth)
        #expect(days(at("")) == ["2026-11-01", "2026-11-17", "2026-10-01", "2026-10-17"])
    }

    @Test func keepsAMonthsLastDayTheLastDayOfTheMonthBefore() {
        #expect(days(at("", "2026-11-30")).suffix(2) == ["2026-10-01", "2026-10-31"])
        #expect(days(at("", "2026-03-31")).suffix(2) == ["2026-02-01", "2026-02-28"])
    }

    @Test func namesLastMonthThisQuarterThisYearAndTheLast12Months() {
        #expect(
            days(at("period=last-month"))
                == ["2026-10-01", "2026-10-31", "2026-09-01", "2026-09-30"])
        #expect(
            days(at("period=this-quarter"))
                == ["2026-10-01", "2026-11-17", "2026-07-01", "2026-08-17"])
        #expect(
            days(at("period=this-year"))
                == ["2026-01-01", "2026-11-17", "2025-01-01", "2025-11-17"])
        #expect(
            days(at("period=last-12-months"))
                == ["2025-12-01", "2026-11-17", "2024-12-01", "2025-11-17"])
    }

    @Test func crossesAYearForLastMonthInJanuary() {
        #expect(
            days(at("period=last-month", "2026-01-09"))
                == ["2025-12-01", "2025-12-31", "2025-11-01", "2025-11-30"])
    }

    @Test func comparesWholeCustomMonthsWithAsManyMonthsBefore() {
        #expect(
            days(at("period=custom&start=2026-03-01&end=2026-03-31")).suffix(2)
                == ["2026-02-01", "2026-02-28"])
        #expect(
            days(at("period=custom&start=2026-01-01&end=2026-03-31")).suffix(2)
                == ["2025-10-01", "2025-12-31"])
    }

    @Test func comparesAnyOtherCustomRangeWithTheSameNumberOfDaysBeforeIt() {
        #expect(
            days(at("period=custom&start=2026-03-10&end=2026-03-19")).suffix(2)
                == ["2026-02-28", "2026-03-09"])
    }

    @Test(arguments: [
        "period=custom&start=2026-03-19&end=2026-03-10",
        "period=custom&start=2026-02-30&end=2026-03-10", "period=custom", "period=fortnight",
        "period=custom&start=2026-5-5&end=2026-05-06",
    ])
    func fallsBackToThisMonthForAnUnusableRangeOrAnUnknownPeriod(_ address: String) {
        #expect(period(address) == .thisMonth)
    }

    @Test func acceptsOneDayAndRefusesABackwardsRange() {
        let day = Self.day("2026-05-05")
        #expect(SpendingPeriod.custom(from: day, to: day) == .custom(day, day))
        #expect(SpendingPeriod.custom(from: day.adding(days: 1), to: day) == nil)
    }

    // MARK: Leap years

    @Test func preservesMonthEndsAndCustomDayCounts() {
        #expect(
            days(at("", "2024-02-29")) == ["2024-02-01", "2024-02-29", "2024-01-01", "2024-01-31"])
        let leap = custom("2024-02-29", "2024-03-02").range(today: Self.day("2024-02-29"))
        #expect(days(leap).suffix(2) == ["2024-02-26", "2024-02-28"])
        #expect(leap.chartMonths.count == 12)
        let winter = custom("2023-12-01", "2024-02-29").range(today: Self.day("2024-02-29"))
        #expect(days(winter).suffix(2) == ["2023-09-01", "2023-11-30"])
        #expect(period("period=custom&start=2023-02-29&end=2024-01-01") == .thisMonth)
    }

    @Test func aLeapDayHasNoSameDayAYearBefore() {
        // The end of February is the end of February.
        #expect(
            days(at("period=this-year", "2024-02-29")).suffix(2) == ["2023-01-01", "2023-02-28"])
        #expect(
            days(at("period=this-year", "2025-02-28")).suffix(2) == ["2024-01-01", "2024-02-29"])
        #expect(days(at("", "2024-03-30")).suffix(2) == ["2024-02-01", "2024-02-29"])
    }

    @Test func nothingIsBeforeTheFirstYear() {
        #expect(custom("0001-01-01", "0001-01-31").range(today: today).previous == nil)
        #expect(custom("0001-01-01", "0001-01-05").range(today: today).previous == nil)
        #expect(custom("0001-01-01", "0001-01-31").range(today: today).chartMonths.count == 1)
    }

    // MARK: Words

    @Test func wordsARangeForTheSubtitle() {
        func words(_ start: String, _ end: String) -> String {
            values.period(Self.day(start), Self.day(end))
        }
        #expect(words("2026-11-01", "2026-11-17") == "November 1 to 17, 2026")
        #expect(words("2026-10-01", "2026-10-31") == "October 2026")
        #expect(words("2026-10-05", "2026-10-05") == "October 5, 2026")
        #expect(words("2025-12-01", "2026-11-17") == "December 1, 2025 to November 17, 2026")
    }

    @Test func namesAMonthAYearOrThePeriodBefore() {
        func name(_ start: String, _ end: String, _ today: String = "2026-11-17") -> String {
            values.previousPeriod(Self.day(start), Self.day(end), today: Self.day(today))
        }
        #expect(name("2026-10-01", "2026-10-17") == "October")
        #expect(name("2025-12-01", "2025-12-31", "2026-01-09") == "December 2025")
        #expect(name("2025-01-01", "2025-11-17") == "2025")
        #expect(name("2026-07-01", "2026-08-17") == "the period before")
    }

    // MARK: Months

    @Test func showsTheTwelveMonthsEndingWithThePeriod() {
        let months = at("").chartMonths
        #expect(months.count == 12)
        #expect(months.first?.iso == "2025-12-01" && months.last?.iso == "2026-11-01")
        #expect(
            at("period=custom&start=2026-03-01&end=2026-03-31").chartMonths.last?.iso
                == "2026-03-01")
    }

    @Test func showsEveryMonthOfALongerPeriodAtMost200() {
        let months = at("period=custom&start=2024-06-01&end=2026-11-17").chartMonths
        #expect(months.count == 30 && months.first?.iso == "2024-06-01")
        let most = at("period=custom&start=1990-01-01&end=2026-11-17").chartMonths
        #expect(most.count == 200 && most.last?.iso == "2026-11-01")
    }

    @Test func opensThisMonthAndLastMonthByNameAndAnyOtherByItsDates() {
        func month(_ iso: String) -> SpendingPeriod {
            .month(of: Self.day(iso), today: today)
        }
        #expect(month("2026-11-01") == .thisMonth)
        #expect(month("2026-10-01") == .lastMonth)
        #expect(month("2026-02-01") == custom("2026-02-01", "2026-02-28"))
        #expect(month("2024-02-01") == custom("2024-02-01", "2024-02-29"))
    }

    // MARK: Steps

    @Test func stepsByWholeMonthsOrByDays() {
        let today = Self.day("2026-12-24")
        func step(_ period: SpendingPeriod, _ forward: Bool) -> SpendingPeriod? {
            period.range(today: today).step(forward: forward, today: today)
        }
        #expect(step(.thisMonth, true) == nil)
        #expect(step(.thisMonth, false) == .lastMonth)
        #expect(step(.lastMonth, true) == .thisMonth)
        #expect(step(.lastMonth, false) == custom("2026-10-01", "2026-10-31"))
        #expect(step(.thisYear, false) == custom("2025-01-01", "2025-12-31"))
        #expect(step(custom("2025-01-01", "2025-12-31"), true) == .thisYear)
        #expect(step(.thisQuarter, false) == custom("2026-07-01", "2026-09-30"))
        let week = custom("2026-12-10", "2026-12-16")
        #expect(step(week, false) == custom("2026-12-03", "2026-12-09"))
        #expect(step(week, true) == custom("2026-12-17", "2026-12-23"))
        // Up to today, and no further.
        #expect(
            step(custom("2026-12-20", "2026-12-23"), true) == custom("2026-12-24", "2026-12-24"))
        #expect(step(custom("0001-01-01", "0001-01-31"), false) == nil)
    }

    // MARK: The address

    @Test func aQueryIsAnAddressOfTheWebsAndBack() throws {
        let excluded = AccountFilter(query: [("exclude_accounts", "a"), ("exclude_accounts", "b")])
        let queries: [(SpendingQuery, String)] = [
            (SpendingQuery(), "/spending"),
            (
                SpendingQuery(period: .last12Months, view: .payees),
                "/spending?period=last-12-months&view=payees"
            ),
            (
                SpendingQuery(
                    period: custom("2026-02-01", "2026-02-28"), category: "expenses.food",
                    accounts: excluded),
                "/spending?period=custom&start=2026-02-01&end=2026-02-28&chart=expenses.food"
                    + "&exclude_accounts=a&exclude_accounts=b"
            ),
        ]
        for (query, address) in queries {
            let route = Route.spending(matching: query)
            #expect(route.webPath == address)
            #expect(Route(webPath: address) == route)
            let data = try Coding.encoder.encode(query)
            #expect(try Coding.decoder.decode(SpendingQuery.self, from: data) == query)
        }
        #expect(
            queries[2].0.described
                == [
                    "period": "custom", "start": "2026-02-01", "end": "2026-02-28",
                    "chart": "expenses.food", "exclude_accounts": ["a", "b"],
                ])
    }

    @Test func aRouteWithACategoryIsStillSpending() {
        let route = Route.spending(category: "expenses.food")
        #expect(route.kind == .spending && route.title == "Spending")
        #expect(route.sidebarRoute == .spending && route.webPage == "/spending")
        // What the page shows is written with the page's own state.
        #expect(route.restorable == .spending)
        #expect(StartPage("spending?chart=expenses.food") == .page(route))
    }
}
