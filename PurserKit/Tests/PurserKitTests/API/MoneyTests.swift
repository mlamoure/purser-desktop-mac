import Foundation
import Testing

@testable import PurserKit

private func money(_ string: String) throws -> Money { try #require(Money(string), "\(string)") }

@Suite struct MoneyTests {
    // The first four are the Linux client's tests/money.rs, without the currency sign, the
    // separators and the spoken form: those belong to the formatting module.
    @Test(arguments: [
        ("-83.1200", "-83.12"), ("3100", "3100.00"), ("0.5", "0.50"),
        ("+1234567.891", "1234567.89"),
    ])
    func roundsServerAmountsToCents(_ sent: String, _ rounded: String) throws {
        #expect(try money(sent).rounded(to: 2).string == rounded)
    }

    @Test(arguments: [
        ("0.005", "0.01"), ("-0.005", "-0.01"), ("9.995", "10.00"), ("999.9999", "1000.00"),
        ("0.0049", "0.00"), ("1.005", "1.01"), ("-1.005", "-1.01"), ("2.675", "2.68"),
    ])
    func roundsHalfAwayFromZero(_ sent: String, _ rounded: String) throws {
        #expect(try money(sent).rounded(to: 2).string == rounded)
    }

    @Test func roundsToWholeUnitsAndKeepsPlacesAskedFor() throws {
        #expect(try money("1234.5").rounded(to: 0).string == "1235")
        #expect(try money("-1234.4999").rounded(to: 0).string == "-1234")
        #expect(try money("0.0000123400").rounded(to: 8).string == "0.00001234")
        #expect(try money("5").rounded(to: 4).string == "5.0000")
    }

    @Test func zeroIsNeverNegative() throws {
        #expect(try money("-0.00").rounded(to: 2).string == "0.00")
        #expect(try money("-0.001").rounded(to: 2).string == "0.00")
        for zero in ["-0", "-0.00", "0", ".0", "+0.0000"] {
            #expect(try !money(zero).isNegative)
            #expect(try money(zero).isZero)
        }
        #expect(try !money("-0.0001").isZero)
    }

    @Test(arguments: [
        "", "-", ".", "-.", "1e5", "12,34", "NaN", "1.2.3", " - 1", "--1", "$5", "٣", "1 000",
        "0x1",
    ])
    func refusesWhatIsNotADecimal(_ bad: String) {
        #expect(Money(bad) == nil)
    }

    @Test func keepsTheServersString() throws {
        #expect(try money("-83.1200").string == "-83.1200")
        #expect(try money("-83.1200").isNegative)
        #expect(try money(" 5.10\n").string == "5.10")
    }

    // The largest amount the server's NUMERIC(20,4) holds, and neighbours a Double cannot tell
    // apart: 9007199254740993 is 2^53 + 1.
    @Test func isExactBeyondADouble() throws {
        let largest = try money("9999999999999999.9999")
        #expect(largest.decimal.description == "9999999999999999.9999")
        #expect(largest.rounded(to: 4).string == "9999999999999999.9999")
        #expect(largest.rounded(to: 2).string == "10000000000000000.00")
        #expect(try money("9007199254740992") != money("9007199254740993"))
        #expect(try money("9007199254740992") < money("9007199254740993"))
        #expect(try money("9007199254740993").decimal.description == "9007199254740993")
        #expect(try money("0.1").decimal + money("0.2").decimal == money("0.3").decimal)
        let longest = String(repeating: "9", count: 38)
        #expect(try money(longest).decimal.description == longest)
        #expect(Money(longest + "9") == nil)
    }

    @Test func comparesByValue() throws {
        let ordered = [
            "-100", "-20.01", "-20", "-0.5", "0", "0.05", "0.5", "9", "9.01", "10", "1000",
        ]
        for (index, low) in ordered.enumerated() {
            for (other, high) in ordered.enumerated() {
                #expect(try (money(low) < money(high)) == (index < other), "\(low) \(high)")
            }
        }
        #expect(try money("5") == money("+05.0000"))
        #expect(try money("5").hashValue == money("5.0000").hashValue)
        #expect(try money("5") != money("-5"))
        #expect(try money("-0.00") == money("0"))
    }

    @Test func negates() throws {
        #expect(try money("380.00").negated.string == "-380.00")
        #expect(try money("-380.00").negated.string == "380.00")
        #expect(try money("+3.10").negated.string == "-3.10")
        #expect(try money("-0.00").negated.string == "0.00")
        #expect(try money("0").negated.string == "0")
    }

    @Test func isAStringInJSON() throws {
        let read = try JSONDecoder().decode([Money].self, from: Data(#"["-83.1200","5"]"#.utf8))
        #expect(read.map(\.string) == ["-83.1200", "5"])
        #expect(try JSONEncoder().encode(read) == Data(#"["-83.1200","5"]"#.utf8))
        for bad in ["[5.1]", #"["five"]"#, "[null]"] {
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode([Money].self, from: Data(bad.utf8))
            }
        }
    }
}
