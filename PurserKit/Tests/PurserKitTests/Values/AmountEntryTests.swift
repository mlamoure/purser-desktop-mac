import Foundation
import Testing

@testable import PurserKit

@Suite struct AmountEntryTests {
    private func typed(_ text: String, _ region: String = "en_US", _ currency: String = "USD")
        -> String?
    {
        values(region).amount(text, currency: currency)?.string
    }

    @Test(arguments: [
        ("12.5", "12.5"), ("1,234.50", "1234.50"), ("$1,234.50", "1234.50"), ("-5", "-5"),
        ("−5", "-5"), ("-$5", "-5"), ("$-5", "-5"), ("+5", "5"), (".5", "0.5"), ("5.", "5"),
        (" 12 ", "12"), ("USD 12", "12"), ("12 usd", nil), ("1,234,567", "1234567"),
        ("1,23", nil), ("12,34,567", nil), ("1.2.3", nil), ("", nil), ("-", nil), ("$", nil),
        ("abc", nil), ("1e5", nil), ("€5", nil), ("-$-5", nil), ("--5", nil), ("1,", nil),
        (",123", nil), ("１２３．４", "123.4"),
    ])
    func american(_ text: String, _ amount: String?) {
        #expect(typed(text) == amount)
    }

    @Test(arguments: [
        ("de_DE", "1.234,50", "EUR", "1234.50"), ("de_DE", "12,5 €", "EUR", "12.5"),
        ("en_DE", "1.234", "EUR", "1234"), ("de_DE", "12.50", "EUR", nil),
        ("fr_FR", "1 234,50", "EUR", "1234.50"), ("fr_FR", "1\u{202F}234,50 €", "EUR", "1234.50"),
        ("fr_FR", "1\u{A0}234", "EUR", "1234"), ("fr_FR", "12 34", "EUR", nil),
        ("ja_JP", "￥1,234", "JPY", "1234"), ("en_JP", "１，２３４", "JPY", "1234"),
        ("de_CH", "1'234.50", "CHF", "1234.50"), ("de_CH", "CHF 1’234.50", "CHF", "1234.50"),
        ("en_IN", "12,34,567.5", "INR", "1234567.5"), ("en_IN", "1,234,567", "INR", nil),
    ])
    func everyRegion(_ region: String, _ text: String, _ currency: String, _ amount: String?) {
        #expect(typed(text, region, currency) == amount)
    }

    /// A zero never stands before a thousands separator: `0,875` is a decimal from another region,
    /// and would become 875.
    @Test(arguments: [
        ("de_DE", "0.875", nil), ("de_DE", "0,875", "0.875"), ("de_DE", "00,875", "0.875"),
        ("de_DE", "0.5", nil), ("de_DE", "1,875", "1.875"), ("de_DE", "1.875", "1875"),
        ("en_US", "0.875", "0.875"), ("en_US", "0,875", nil), ("en_US", "00,875", nil),
        ("en_US", "0.5", "0.5"), ("en_US", "1,875", "1875"), ("en_US", "1.875", "1.875"),
        ("en_IN", "0.875", "0.875"), ("en_IN", "0,875", nil), ("en_IN", "00,875", nil),
        ("en_IN", "0.5", "0.5"), ("en_IN", "1,875", "1875"), ("en_IN", "1.875", "1.875"),
        ("en_US", "0,123,456", nil), ("en_US", "-0,875", nil), ("de_DE", "0.875,00", nil),
    ])
    func aZeroIsNoGroupOfThousands(_ region: String, _ text: String, _ amount: String?) {
        #expect(values(region).amount(text, currency: "USD") == Money(amount))
    }

    /// No thousands in a percentage, so there a separator of them is a mistake for the other one.
    @Test(arguments: [
        ("de_DE", "0.875", nil), ("de_DE", "0,875", "0.875"), ("de_DE", "00,875", "0.875"),
        ("de_DE", "0.5", nil), ("de_DE", "1,875", "1.875"), ("de_DE", "1.875", nil),
        ("en_US", "0.875", "0.875"), ("en_US", "0,875", nil), ("en_US", "00,875", nil),
        ("en_US", "0.5", "0.5"), ("en_US", "1,875", nil), ("en_US", "1.875", "1.875"),
        ("en_IN", "0.875", "0.875"), ("en_IN", "0,875", nil), ("en_IN", "00,875", nil),
        ("en_IN", "0.5", "0.5"), ("en_IN", "1,875", nil), ("en_IN", "1.875", "1.875"),
        ("en_US", "6.375%", "6.375"), ("en_US", "6.375 %", "6.375"), ("de_DE", "6,375 %", "6.375"),
        ("en_US", "%", nil), ("en_US", "", nil),
    ])
    func aPercentageHasNoThousands(_ region: String, _ text: String, _ amount: String?) {
        #expect(values(region).typedPercentage(text) == Money(amount))
    }

    /// French-speaking Switzerland writes money with a point and numbers with a comma, on some
    /// versions of macOS: neither separates thousands, so both are decimals.
    @Test(arguments: [
        ("0.875", "0.875"), ("0,875", "0.875"), ("00,875", "0.875"), ("0.5", "0.5"),
        ("1,875", "1.875"), ("1.875", "1.875"),
    ])
    func frenchSwitzerlandNeverReadsThousands(_ text: String, _ amount: String) {
        let values = values("fr_CH")
        for read in [values.amount(text, currency: "CHF"), values.typedPercentage(text)] {
            #expect(read == nil || read == Money(amount))
        }
        let point = values.locale.decimalSeparator ?? "."
        #expect(typed("0\(point)875", "fr_CH", "CHF") == "0.875")
        #expect(values.typedPercentage("1\(point)875")?.string == "1.875")
        // The apostrophe is what separates thousands there.
        for mark in ["'", "\u{2019}"] {
            #expect(typed("0\(mark)875", "fr_CH", "CHF") == nil)
            #expect(typed("1\(mark)234.50", "fr_CH", "CHF") == "1234.50")
            #expect(values.typedPercentage("1\(mark)875") == nil)
        }
    }

    /// `1.875` for `1,875` cannot be told from a thousand and more, so what was read is shown, in a
    /// form that differs from what was typed.
    @Test(arguments: [
        ("de_DE", "1.875", "1875", "1875,00"), ("de_DE", "1,875", "1,875", "1,875"),
        ("en_US", "1,875", "1875", "1875.00"), ("en_US", "1.875", "1.875", "1.875"),
        ("en_IN", "1,00,000", "100000", "100000.00"), ("en_US", "40", "40", "40.00"),
        ("en_US", "0.0000123400", "0.00001234", "0.00001234"),
    ])
    func whatWasReadIsShown(
        _ region: String, _ text: String, _ shares: String, _ price: String
    ) throws {
        let values = values(region)
        let read = try #require(values.amount(text, currency: "USD"))
        #expect(values.asRead(read) == shares)
        #expect(values.asRead(read, currency: "USD") == price)
    }

    /// An example in a message can be typed as it stands.
    @Test func examplesAreWrittenAsTheRegionDoes() {
        #expect(values("de_DE").exampleAmount == "1234,50")
        #expect(values("en_US").exampleAmount == "1234.50")
        #expect(values("de_DE").exampleRate == "6,375" && values("en_IN").exampleRate == "6.375")
        for region in ["de_DE", "en_US", "fr_CH", "en_IN"] {
            let values = values(region)
            #expect(values.amount(values.exampleAmount, currency: "USD") == Money("1234.50"))
            #expect(values.typedPercentage(values.exampleRate) == Money("6.375"))
        }
    }

    @Test func editingKeepsTheAmount() throws {
        for region in ["en_US", "de_DE", "fr_FR", "ja_JP", "de_CH", "en_IN"] {
            for amount in ["500.0000", "12.3450", "-7", "1234567.8900", "0.0001"] {
                let money = try #require(Money(amount))
                let text = values(region).editable(money, currency: "USD")
                #expect(values(region).amount(text, currency: "USD") == money, "\(region) \(text)")
            }
        }
        #expect(values().editable(Money("500.0000")!, currency: "USD") == "500.00")
        #expect(values().editable(Money("12.3450")!, currency: "USD") == "12.345")
        #expect(values("de_DE").editable(Money("-1234.5")!, currency: "EUR") == "-1234,50")
        #expect(values("ja_JP").editable(Money("1200.0000")!, currency: "JPY") == "1200")
    }

    /// Money and numbers have separators of their own there. Nothing is read in two ways.
    @Test func aRegionsTwoWaysOfWritingAreNeverMisread() {
        func read(_ text: String, _ region: String) -> Money? {
            values(region).amount(text, currency: region == "de_AT" ? "EUR" : "CHF")
        }
        #expect(read("1.234,50", "de_AT") == Money("1234.5"))
        #expect(read("1 234,50", "de_AT") == Money("1234.5"))
        #expect(read("1234.50", "de_AT") == nil)
        #expect(read("1.234.567,50", "de_AT") == Money("1234567.5"))
        // Which separators French-speaking Switzerland has depends on the macOS version.
        for text in ["1'234.50", "1 234,50", "1 234.50", "1234,50", "1234.50"] {
            let amount = read(text, "fr_CH")
            #expect(amount == nil || amount == Money("1234.5"), "\(text)")
        }
        #expect(read("1.234,50", "fr_CH") == nil)
        #expect(read("1,234.50", "fr_CH") == nil)
    }

    /// What the app shows can be copied into a field.
    @Test func readsWhatItWrites() throws {
        for region in [
            "en_US", "en_DE", "de_DE", "fr_FR", "en_FR", "ja_JP", "de_CH", "en_IN", "fr_CH",
            "de_AT", "it_CH", "pt_PT",
        ] {
            for currency in ["USD", "EUR", "JPY", "CHF"] {
                for amount in ["1234567.00", "1234.50", "-83"] {
                    if currency == "JPY", amount.contains(".5") { continue }
                    let money = try #require(Money(amount))
                    let text = values(region).money(money, currency: currency)
                    #expect(
                        values(region).amount(text, currency: currency) == money,
                        "\(region) \(text)")
                }
            }
        }
    }
}
