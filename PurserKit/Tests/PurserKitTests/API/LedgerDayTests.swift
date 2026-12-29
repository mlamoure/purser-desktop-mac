import Foundation
import Testing

@testable import PurserKit

private func day(_ iso: String) throws -> LedgerDay { try #require(LedgerDay(iso), "\(iso)") }

@Suite struct LedgerDayTests {
    @Test(arguments: [
        "2026-02-30", "2026-02-29", "1900-02-29", "2026-13-01", "2026-00-10", "2026-01-00",
        "2026-04-31", "2026-1-01", "26-01-01", "", "2026-01", "2026/01/01", "2026-01-01T00:00:00Z",
        "-026-01-01", "2026-+1-01",
    ])
    func refusesWhatIsNotADay(_ bad: String) {
        #expect(LedgerDay(bad) == nil)
    }

    @Test func readsItsParts() throws {
        let leap = try day("2028-02-29")
        #expect((leap.year, leap.month, leap.day) == (2028, 2, 29))
        #expect(leap.iso == "2028-02-29")
        #expect(try day("0099-01-05").iso == "0099-01-05")
    }

    @Test func addsDays() throws {
        #expect(try day("2026-12-31").adding(days: 1).iso == "2027-01-01")
        #expect(try day("2028-02-28").adding(days: 1).iso == "2028-02-29")
        #expect(try day("2026-03-01").adding(days: -1).iso == "2026-02-28")
        #expect(try day("2026-12-13").adding(days: 0).iso == "2026-12-13")
        #expect(try day("1970-01-01").adding(days: -719_468).iso == "0000-03-01")
    }

    @Test func countsDaysAsTheCalendarDoes() throws {
        #expect(try day("1970-01-01").ordinal == 0)
        #expect(try day("2000-03-01").ordinal == 11_017)
        // Every day of 800 years follows the one before, and reads back as itself.
        var current = try day("1800-01-01")
        let start = current.ordinal
        for step in 1...292_194 {
            let next = current.adding(days: 1)
            guard next > current, next.ordinal == start + step, LedgerDay(next.iso) == next else {
                Issue.record("\(current.iso) is followed by \(next.iso)")
                return
            }
            current = next
        }
        #expect(current.iso == "2600-01-01")
    }

    @Test func spansThisMonthAndTheMonthBefore() throws {
        let last = try day("2027-03-31")
        #expect(last.monthStart.iso == "2027-03-01")
        #expect(try last.previousMonthToDate == day("2027-02-01")...day("2027-02-28"))
        #expect(
            try day("2027-01-15").previousMonthToDate == day("2026-12-01")...day("2026-12-15"))
    }

    @Test func isAStringInJSON() throws {
        let read = try JSONDecoder().decode([LedgerDay].self, from: Data(#"["2026-12-13"]"#.utf8))
        #expect(try read == [day("2026-12-13")])
        #expect(try JSONEncoder().encode(read) == Data(#"["2026-12-13"]"#.utf8))
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode([LedgerDay].self, from: Data(#"["2026-02-30"]"#.utf8))
        }
    }
}
