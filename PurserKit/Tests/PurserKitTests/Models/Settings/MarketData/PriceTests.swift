import Foundation
import Testing

@testable import PurserKit

@Suite struct PriceTests {
    private let values = Values.sample

    @Test(arguments: [
        (
            #"{"fetched": 3, "symbols": 3, "failed": [], "accounts_projected": 2}"#,
            "Fetched 3 closes for 3 symbols. Re-valued 2 accounts."
        ),
        (
            #"{"fetched": 0, "symbols": 0, "skipped": "no provider", "failed": [], "accounts_projected": 0}"#,
            "Nothing fetched: no provider. Re-valued 0 accounts."
        ),
        (
            #"{"fetched": 1, "symbols": 2, "failed": [{"symbol": "EXCO", "status": 404, "reason": "not found"}], "accounts_projected": 1}"#,
            "Fetched 1 close for 2 symbols. 1 symbol failed: EXCO (HTTP 404, not found). Re-valued 1 account."
        ),
    ])
    func whatFetchNowDid(_ answer: String, _ words: String) throws {
        #expect(PriceWords.fetched(try json(answer), values) == words)
    }

    @Test func testsAndSourcesInWords() throws {
        let good = PriceWords.tested(try json(#"{"ok": true, "provider": "tiingo"}"#))
        #expect(good.isGood && good.words == "Connection OK: tiingo answered with the saved key.")
        #expect(
            PriceWords.tested(try json(#"{"ok": true, "provider": "coinbase"}"#)).words
                == "Connection OK: coinbase answered.")
        let bad = PriceWords.tested(
            try json(#"{"ok": false, "reason": "the provider refused it", "status": 401}"#))
        #expect(!bad.isGood)
        #expect(bad.words == "Connection test failed: the provider refused it (HTTP 401).")
        #expect(PriceWords.source("manual", values) == "Entered by hand")
        #expect(PriceWords.source("eodhd", values) == "EODHD")
        #expect(Benchmark("SPY").name == "S&P 500 (SPY)")
        #expect(Benchmark("GSPC.INDX").name == "GSPC.INDX")
        #expect(SymbolSetting.pair("btc") == "BTC-USD")
        #expect(SymbolSetting.pair("ETH-EUR") == "ETH-EUR")
    }

    @Test func aSymbolIsOneStepOfAnAddress() {
        #expect(SymbolSetting.path("A+B") == "/prices/symbols/A%2BB")
        #expect(SymbolSetting.path("É") == "/prices/symbols/%C3%89")
        #expect(SymbolSetting.path("../other") == nil)
        #expect(SymbolSetting.path(" ") == nil)
    }

    @Test func whatHasNoFreshPriceIsNamed() throws {
        let status = try json(
            """
            {"last_run_at": null, "crypto_provider": "none", "symbols": [
              {"symbol": "EXCO", "close": "12.50", "stale": true, "kind": "security"},
              {"symbol": "BTC", "close": null, "stale": false, "kind": "crypto"}],
             "last_failure": {"symbol": "EXCO", "status": 404, "at": "2026-12-19T06:30:00Z"}}
            """)
        let lines = PriceWords.status(status, values)
        #expect(
            lines.map(\.words.plain) == [
                "Last run: never.", "Latest price fetched: none yet.",
                "Last failure: EXCO (HTTP 404) on Dec 19, 2026 at 6:30 AM.",
                "Purser prices 2 symbols. Stale: EXCO. No price: BTC.",
                "Crypto prices are off, so Purser fetches no price for BTC. Choose a provider under "
                    + "Crypto, or enter their prices by hand.",
            ])
        #expect(lines.map(\.isProblem) == [false, false, true, false, false])
    }

    @Test func aSymbolKeepsItsTypeUntilOneIsChosen() throws {
        let known = [
            SymbolSetting(try json(#"{"symbol": "BTC", "kind": "crypto", "aliases": {}}"#))
        ]
        #expect(known[0].ticker("coinbase") == "BTC-USD" && known[0].ticker("tiingo") == nil)
        var form = SymbolForm(known: known)
        #expect(form.problem == SymbolSetting.tickerProblem)
        form.symbol = "btc"
        #expect(form.isCrypto && form.requests.count == 1)
        guard case .json(let body)? = form.requests[0].body else { throw Missing() }
        #expect(body["kind"] == nil)
        form.isCrypto = false
        form.isSkipped = true
        form.dropsFetched = true
        #expect(
            form.requests.map { "\($0.method) \($0.path)" } == [
                "PUT /prices/symbols/btc", "DELETE /prices/symbols/btc/provider-closes",
            ])
    }

    private struct Missing: Error {}
}
