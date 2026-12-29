import Foundation
import Testing

@testable import PurserKit

@Suite struct DateValueTests {
    private func day(_ iso: String) throws -> LedgerDay { try #require(LedgerDay(iso)) }

    @Test func days() throws {
        let values = values()
        let christmasEve = try day("2026-12-24")
        #expect(values.day(christmasEve) == "Dec 24, 2026")
        #expect(values.day(try day("2026-01-05")) == "Jan 5, 2026")
        #expect(values.day(try day("2028-02-29")) == "Feb 29, 2028")
        #expect(values.day(nil) == "—")
        #expect(values.day(christmasEve, .long) == "December 24, 2026")
        #expect(values.day(christmasEve, .monthAndDay) == "Dec 24")
        #expect(values.day(christmasEve, .inYear(of: try day("2026-01-01"))) == "Dec 24")
        #expect(values.day(christmasEve, .inYear(of: try day("2027-01-01"))) == "Dec 24, 2026")
    }

    @Test(arguments: ["Pacific/Honolulu", "Pacific/Kiritimati"])
    func noTimeZoneMovesADay(_ zone: String) throws {
        #expect(values(zone: zone).day(try day("2026-11-17")) == "Nov 17, 2026")
    }

    @Test(arguments: [
        ("en_DE", "24. Dec 2026", "1. to 24. December 2026"),
        ("de_DE", "24. Dez. 2026", "1.–24. Dezember 2026"),
        ("en_FR", "24 Dec 2026", "1 to 24 December 2026"),
        ("fr_FR", "24 déc. 2026", "1–24 décembre 2026"),
        ("en_JP", "Dec 24, 2026", "December 1 to 24, 2026"),
        ("ja_JP", "2026年12月24日", "2026年12月1日～24日"),
    ])
    func eachRegionWritesItsWay(_ region: String, _ medium: String, _ period: String) throws {
        let values = values(region)
        let end = try day("2026-12-24")
        #expect(plain(values.day(end)) == medium)
        #expect(plain(values.period(end.monthStart, end)) == period)
    }

    /// A ledger month is a Gregorian month, whatever calendar the region counts in.
    @Test(arguments: [
        ("en_TH", "December 2026", "24 Dec 2026"), ("en_SA", "December 2026", "24 Dec 2026"),
        ("en_US@calendar=islamic", "December 2026", "Dec 24, 2026"),
    ])
    func theLedgersMonthsAreGregorian(_ region: String, _ month: String, _ medium: String) throws {
        let values = values(region)
        let day = try day("2026-12-24")
        #expect(values.month(day) == month)
        #expect(plain(values.day(day)) == medium)
        #expect(values.monthNames.first == "January" && values.monthNames.count == 12)
        #expect(values.weekdayDate(day).contains("December"))
    }

    @Test func months() throws {
        let values = values()
        let january = try day("2026-01-15")
        #expect(values.month(january) == "January 2026")
        #expect(values.month(january, short: true) == "Jan 2026")
        #expect(values.month(january, short: true, year: false) == "Jan")
    }

    @Test(arguments: [
        ("2026-12-01", "2026-12-31", "December 2026"),
        ("2028-02-01", "2028-02-29", "February 2028"),
        ("2026-12-24", "2026-12-24", "December 24, 2026"),
        ("2026-12-01", "2026-12-24", "December 1 to 24, 2026"),
        ("2026-11-01", "2026-12-24", "November 1 to December 24, 2026"),
        ("2025-12-01", "2026-03-03", "December 1, 2025 to March 3, 2026"),
        ("2026-12-24", "2026-12-01", "Dec 24, 2026 to Dec 1, 2026"),
    ])
    func periods(_ start: String, _ end: String, _ words: String) throws {
        #expect(values().period(try day(start), try day(end)) == words)
    }

    @Test func periodsOfThisYearLeaveItOut() throws {
        let values = values()
        let today = try day("2026-12-24")
        func period(_ start: String, _ end: String) throws -> String {
            values.period(try day(start), try day(end), today: today)
        }
        #expect(try period("2026-11-01", "2026-11-24") == "November 1 to 24")
        #expect(try period("2026-11-01", "2026-11-30") == "November")
        #expect(try period("2026-11-05", "2026-11-05") == "November 5")
        #expect(try period("2025-11-01", "2025-11-30") == "November 2025")
    }

    @Test func thePeriodBefore() throws {
        let values = values()
        func name(_ start: String, _ end: String, _ today: String = "2026-12-24") throws -> String {
            values.previousPeriod(try day(start), try day(end), today: try day(today))
        }
        #expect(try name("2026-11-01", "2026-11-24") == "November")
        #expect(try name("2025-12-01", "2025-12-31", "2026-01-10") == "December 2025")
        #expect(try name("2025-01-01", "2025-12-24") == "2025")
        #expect(try name("2026-07-01", "2026-09-30") == "the period before")
    }

    @Test func rangesWithAnOpenEnd() throws {
        let values = values()
        let (first, last) = (try day("2026-12-01"), try day("2026-12-24"))
        #expect(values.range(DayRange(start: first, end: last)) == "December 1 to 24, 2026")
        #expect(values.range(DayRange(start: first)) == "From Dec 1, 2026")
        #expect(values.range(DayRange(end: last)) == "Through Dec 24, 2026")
        #expect(DayRange(start: last, end: first).problem() != nil)
        #expect(DayRange(start: first, end: last).problem(whole: true) == nil)
        #expect(DayRange(start: first).problem() == nil)
        #expect(DayRange(start: first).problem(whole: true) != nil)
    }

    // 2025-12-24 23:46:40 UTC
    private let now = Date(timeIntervalSince1970: 1_766_620_000)

    @Test(arguments: [
        (5, "just now"), (-300, "just now"), (180, "3 minutes ago"), (3_600, "1 hour ago"),
        (86_405, "yesterday"), (8 * 86_400, "last week"), (70 * 86_400, "2 months ago"),
        (400 * 86_400, "last year"),
    ])
    func howLongAgo(_ seconds: Int, _ words: String) {
        let then = now.addingTimeInterval(TimeInterval(-seconds))
        #expect(values().relative(then, now: now) == words)
    }

    @Test func moments() {
        let values = values()
        func time(_ secondsAgo: TimeInterval, _ values: Values) -> String {
            plain(values.time(now.addingTimeInterval(-secondsAgo), now: now))
        }
        #expect(time(3_600, values) == "Today 10:46 PM")
        #expect(time(5 * 86_400, values) == "Dec 19 at 11:46 PM")
        #expect(time(400 * 86_400, values) == "Nov 19, 2024 at 11:46 PM")
        #expect(time(3_600, PurserKitTests.values("en_DE")) == "Today 22:46")
        // The household's clock, not the Mac's: it is the 25th there already.
        let tokyo = PurserKitTests.values(zone: "Asia/Tokyo")
        #expect(time(0, tokyo) == "Today 8:46 AM")
        #expect(time(10 * 3_600, tokyo) == "Dec 24 at 10:46 PM")
        #expect(values.time(nil) == "—")
        #expect(
            plain(values.timeAndAge(now.addingTimeInterval(-300), now: now))
                == "Today 11:41 PM · 5 minutes ago")
    }

    @Test func aDayAndItsDate() throws {
        for iso in ["1969-12-31", "1970-01-01", "2026-12-24", "2028-02-29"] {
            #expect(LedgerDay(start: try day(iso).start) == (try day(iso)))
        }
        let moment = Date(timeIntervalSince1970: 1_766_620_000)
        #expect(LedgerDay(moment, in: .gmt).iso == "2025-12-24")
        #expect(LedgerDay(moment, in: TimeZone(identifier: "Asia/Tokyo")!).iso == "2025-12-25")
        #expect(
            LedgerDay(moment, in: TimeZone(identifier: "Pacific/Honolulu")!).iso == "2025-12-24")
    }
}
