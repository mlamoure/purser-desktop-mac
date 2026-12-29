import Foundation
import Testing

@testable import PurserKit

/// Values as each region writes them. The app has one language, English, so macOS gives it the
/// region's formats with English names (`en_DE`); `de_DE` and the like are checked too.
func values(_ region: String = "en_US", zone: String = "GMT") -> Values {
    Values(locale: Locale(identifier: region), timeZone: TimeZone(identifier: zone)!)
}

/// Written with ordinary spaces: the system uses several others.
func plain(_ text: String) -> String {
    text.replacing(/[\u{A0}\u{202F}\u{2009}]/, with: " ")
}

@Suite struct MoneyValueTests {
    private func money(
        _ amount: String, _ currency: String = "USD", _ sign: Values.SignStyle = .automatic,
        places: Int? = nil, in region: String = "en_US"
    ) throws -> String {
        let amount = try #require(Money(amount))
        return plain(
            values(region).money(amount, currency: currency, sign: sign, places: places))
    }

    @Test(arguments: [
        ("284704.3500", "$284,704.35"), ("1234.5", "$1,234.50"), ("-380.00", "-$380.00"),
        ("0", "$0.00"), ("+12", "$12.00"), (".5", "$0.50"), ("007.10", "$7.10"),
        ("1234567890123456.7812", "$1,234,567,890,123,456.78"),
        ("9999999999999999.9999", "$10,000,000,000,000,000.00"),
        // Half away from zero. Through a binary float 2.675 would be 2.67.
        ("1.005", "$1.01"), ("-1.005", "-$1.01"), ("1.0049", "$1.00"), ("2.675", "$2.68"),
        ("999.995", "$1,000.00"), ("-83.1250", "-$83.13"),
        // No minus sign on what rounds to zero.
        ("-0.001", "$0.00"), ("-0.0000", "$0.00"),
    ])
    func dollars(_ amount: String, _ shown: String) throws {
        #expect(try money(amount) == shown)
    }

    @Test(arguments: [
        ("-50", "EUR", "-€50.00"), ("-12.5", "GBP", "-£12.50"), ("12.5", "CAD", "CA$12.50"),
        ("9.5", "CHF", "CHF 9.50"), ("1234.5", "JPY", "¥1,235"), ("12.5", "usd", "$12.50"),
        ("12.5", "", "$12.50"), ("-5", "Q1", "Q1 -5.00"),
    ])
    func theCurrencyIsTheValuesOwn(_ amount: String, _ currency: String, _ shown: String) throws {
        #expect(try money(amount, currency) == shown)
    }

    @Test(arguments: [
        ("en_DE", "-1234.5", "EUR", "-1.234,50 €"), ("de_DE", "-1234.5", "EUR", "-1.234,50 €"),
        ("fr_FR", "-1234.5", "EUR", "-1 234,50 €"), ("en_JP", "-1234.5", "JPY", "-¥1,235"),
        ("ja_JP", "1234.5", "JPY", "¥1,235"), ("de_DE", "1234.5", "JPY", "1.235 ¥"),
    ])
    func eachRegionWritesItsWay(
        _ region: String, _ amount: String, _ currency: String, _ shown: String
    ) throws {
        // The yen sign has a full-width form in Japanese.
        #expect(try money(amount, currency, in: region).replacing("￥", with: "¥") == shown)
    }

    @Test func signs() throws {
        #expect(try money("5", "USD", .always) == "+$5.00")
        #expect(try money("-5", "USD", .always) == "-$5.00")
        #expect(try money("0", "USD", .always) == "$0.00")
        #expect(try money("0.001", "USD", .always) == "$0.00")
        #expect(try money("-5", "USD", .never) == "$5.00")
    }

    @Test func placesReplaceTheCurrencys() throws {
        #expect(try money("1234.5", places: 0) == "$1,235")
        #expect(try money("-0.4", places: 0) == "$0")
        #expect(try money("12.3456", places: 4) == "$12.3456")
        let values = values()
        #expect(values.coinPrice(Money("0.0000123400"), currency: "USD") == "$0.00001234")
        #expect(values.coinPrice(Money("0.00000000005"), currency: "USD") == "$0.0000000001")
        #expect(values.coinPrice(Money("97123.0000000000"), currency: "USD") == "$97,123.00")
        #expect(values.threshold(Money("500.0000"), currency: "USD") == "$500")
        #expect(values.threshold(Money("12.5"), currency: "USD") == "$12.50")
        #expect(values.nonzeroMoney(Money("0.0012"), currency: "USD") == "$0.0012")
        #expect(values.nonzeroMoney(Money("0"), currency: "USD") == "$0.00")
    }

    @Test func whatNobodyKnowsIsADash() {
        let values = values()
        #expect(values.money(nil, currency: "USD") == "—")
        #expect(values.estimate(nil, currency: "USD") == "—")
        #expect(values.coinPrice(nil, currency: "USD") == "—")
        #expect(values.change(nil, currency: "USD", from: "November") == "—")
        #expect(values.spokenMoney(nil, currency: "USD") == "not known")
    }

    @Test(arguments: [
        ("950.4900", "$950"), ("999.5", "$1K"), ("999999.99", "$1M"), ("12345.6789", "$12.3K"),
        ("12000", "$12K"), ("-1250000.00", "-$1.25M"), ("4000000000", "$4B"),
        ("1999.95", "$2K"), ("-0.4", "$0"),
    ])
    func compact(_ amount: String, _ shown: String) throws {
        let amount = try #require(Money(amount))
        #expect(values().compactMoney(amount, currency: "USD") == shown)
    }

    /// The lines of an axis are told apart, and each label is near what its line stands at.
    @Test(arguments: [
        ("12.90 12.50 12.10", "$12.90 $12.50 $12.10"),
        ("0.0000129 0.0000121", "$0.0000129 $0.0000121"),
        ("15.50 10 0", "$15.50 $10.00 $0.00"), ("8 5 0", "$8 $5 $0"), ("12.90", "$12.90"),
        ("950", "$950"), ("640.37 590.12", "$640 $590"), ("142.10 100 31.25", "$142 $100 $31"),
        ("1420 1200 990", "$1.4K $1.2K $990"),
        ("2350.40 2340 2331.10", "$2,350.40 $2,340.00 $2,331.10"), ("0", "$0"), ("", ""),
    ])
    func anAxisTellsItsLinesApart(_ lines: String, _ labels: String) {
        let lines = lines.split(separator: " ").compactMap { Money(String($0)) }
        #expect(
            values().axisMoney(lines, currency: "USD").joined(separator: " ") == labels)
    }

    @Test func aPartOfACentIsSpoken() {
        let values = values()
        #expect(values.spokenNonzeroMoney(Money("-0.0040"), currency: "USD") == "minus $0.0040")
        #expect(values.spokenNonzeroMoney(Money("-5"), currency: "USD") == "minus $5.00")
    }

    @Test func compactFollowsTheRegion() throws {
        let amount = try #require(Money("1250000"))
        #expect(plain(values("de_DE").compactMoney(amount, currency: "EUR")) == "1,25 Mio. €")
        #expect(plain(values("fr_FR").compactMoney(amount, currency: "EUR")) == "1,25 M €")
        #expect(values("ja_JP").compactMoney(amount, currency: "USD") == "$125万")
    }

    @Test func estimatesAndSpeech() {
        let values = values()
        #expect(values.estimate(Money("-1234.565"), currency: "USD") == "≈ −$1,234.57")
        #expect(values.estimate(Money("-0.001"), currency: "USD") == "≈ $0.00")
        #expect(values.estimate(Money("5"), currency: "USD", sign: .always) == "≈ +$5.00")
        #expect(values.spokenMoney(Money("-5"), currency: "USD") == "minus $5.00")
        #expect(values.spokenMoney(Money("5"), currency: "USD") == "$5.00")
        #expect(values.spokenMoney(Money("5"), currency: "USD", sign: .always) == "plus $5.00")
        #expect(
            values.spokenMoney(Money("-95"), currency: "USD", estimated: true)
                == "estimated minus $95.00")
        #expect(values.spokenMoney(Money("-0.001"), currency: "USD") == "$0.00")
    }

    @Test func changes() {
        let values = values()
        func change(_ amount: String, _ previous: String) -> String {
            values.change(Money(amount), currency: "USD", from: previous)
        }
        #expect(change("46.30", "November") == "$46.30 more than November")
        #expect(change("-18.2", "November") == "$18.20 less than November")
        #expect(change("0.001", "November") == "the same as November")
    }

    @Test(arguments: [
        ("30.0000000000", "30"), ("12.50", "12.5"), ("0.12345678", "0.123457"),
        ("-1234.5", "-1,234.5"), ("0", "0"), ("-0.0000001", "0"), ("", "—"), ("abc", "abc"),
    ])
    func units(_ value: String, _ shown: String) {
        #expect(values().units(value) == shown)
    }

    @Test func percents() {
        let values = values()
        #expect(values.percent("23.7807", places: 2) == "23.78%")
        #expect(values.percent("-1.005", places: 2) == "-1.01%")
        #expect(values.percent("0", places: 2) == "0.00%")
        #expect(values.percent("58.07", places: 0) == "58%")
        #expect(values.percent("-0.2", places: 0) == "0%")
        #expect(values.percent("", places: 2) == "—")
        #expect(plain(PurserKitTests.values("de_DE").percent("23.7807", places: 2)) == "23,78 %")
        #expect(values.percent(67) == "67%")
        #expect(plain(PurserKitTests.values("fr_FR").percent(67)) == "67 %")
        #expect(values.percent(ofOne: Decimal(string: "0.915")!) == "92%")
        #expect(plain(PurserKitTests.values("fr_FR").units("1234.5")) == "1 234,5")
    }

    @Test func shares() {
        let values = values()
        #expect(values.share(58, of: Money("3073.58")) == Share(label: "58%", width: 58))
        #expect(values.share(0, of: Money("0.01"))?.label == "<1%")
        #expect(values.share(0, of: Money("0"))?.label == "0%")
        #expect(values.share(0, of: Money("-5"))?.label == "0%")
        #expect(values.share(150, of: Money("150"))?.width == 100)
        #expect(values.share(nil, of: Money("1")) == nil)
    }

    @Test func counts() {
        #expect(values().count(1, "transaction", "transactions") == "1 transaction")
        #expect(values().count(0, "transaction", "transactions") == "0 transactions")
        #expect(values("en_DE").count(1204, "match", "matches") == "1.204 matches")
    }
}
