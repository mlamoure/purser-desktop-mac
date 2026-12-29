import Foundation

/// A service that has prices, and what its own pages say of using it.
public struct PriceProvider: Hashable, Sendable, Identifiable {
    public let id: String
    public let help: String
    /// The words before, in and after the link to its terms.
    public let terms: (before: String, link: String, after: String)
    public let termsPage: URL?

    public static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    public static func find(_ id: String) -> PriceProvider? { all.first { $0.id == id } }

    private static let all = [
        PriceProvider(
            id: "tiingo",
            help: "US stocks, ETFs and mutual funds. A free account and API key at tiingo.com.",
            terms: (
                "", "Tiingo's pricing page",
                " says its free plan is for your own personal use only."
            ),
            termsPage: URL(string: "https://www.tiingo.com/about/pricing")),
        PriceProvider(
            id: "eodhd",
            help: "Exchanges worldwide (e.g. VOD.LSE, SHOP.TO) and US mutual funds. A free key "
                + "allows 20 requests a day and one year of history; a paid plan lifts both. London "
                + "prices are in pence.",
            terms: ("", "EODHD's terms", " apply."),
            termsPage: URL(string: "https://eodhd.com/financial-apis/terms-conditions")),
        PriceProvider(
            id: "coinbase", help: "",
            terms: ("No key. ", "Coinbase's Market Data Terms", " apply and allow personal use."),
            termsPage: URL(string: "https://www.coinbase.com/legal/market_data")),
    ]

    public static let stocks = ["none", "tiingo", "eodhd"]
    public static let crypto = ["none", "coinbase"]
}

/// What the Market Data pane says.
public enum PriceWords {
    public static let scope =
        "Market data prices the holdings of every account that isn't connected through SimpleFIN. "
        + "SimpleFIN accounts are valued by your bank."
    public static let stocksHelp =
        "The provider is asked for the daily closes of your stocks, ETFs and funds. It sees ticker "
        + "symbols only, never share counts, accounts or values. If it doesn't carry a symbol, the "
        + "fallback provider is asked."
    public static let cryptoHelp =
        "The provider is asked for the daily US dollar price of each coin you hold, by its ticker "
        + "only. Only symbols typed crypto are sent to it, and never to the stocks and funds "
        + "provider."
    public static let benchmarksHelp =
        "Investment performance is compared with these, given the same deposits. The first is the "
        + "default."
    public static let classesHelp =
        "Your target mix compares a scope with one fund per asset class, weighted by the scope's "
        + "target. A class left empty has no fund, so a target that gives it a share cannot be "
        + "compared."
    public static let symbolsHelp =
        "Use this when a provider spells a ticker differently (EODHD lists Vodafone in London as "
        + "VOD.LSE), to make a symbol crypto, or to stop Purser asking providers for a symbol none "
        + "of them carry. Changing a ticker or the type asks the provider again."

    public static let staleDays = 1...365
    public static let staleProblem = "Stale after must be a whole number of days, 1 to 365."

    /// ` (HTTP 404, not found)`.
    private static func detail(_ failure: JSONValue) -> String {
        let parts = [failure.number("status").map { "HTTP \($0)" }, failure.text("reason")]
            .compactMap(\.self)
        return parts.isEmpty ? "" : " (\(parts.joined(separator: ", ")))"
    }

    /// What Fetch Now did.
    static func fetched(_ result: JSONValue, _ values: Values) -> String {
        let reasons = ["skipped", "crypto_skipped"].compactMap { result.text($0) }
            .joined(separator: "; ")
        let count = result.number("fetched") ?? 0
        var words: String
        if !reasons.isEmpty, count == 0 {
            words = "Nothing fetched: \(reasons)."
        } else {
            words =
                "Fetched \(values.count(count, "close", "closes")) for "
                + "\(values.count(result.number("symbols") ?? 0, "symbol", "symbols"))."
            if !reasons.isEmpty { words += " Not asked: \(reasons)." }
        }
        let failed = result.list("failed")
        if !failed.isEmpty {
            let each = failed.map { "\($0.text("symbol") ?? "?")\(detail($0))" }
            words +=
                " \(values.count(failed.count, "symbol", "symbols")) failed: "
                + "\(each.joined(separator: ", "))."
        }
        let accounts = values.count(
            result.number("accounts_projected") ?? 0, "account", "accounts")
        return "\(words) Re-valued \(accounts)."
    }

    /// Why a test failed: `the provider refused it (HTTP 401)`.
    static func refusal(_ test: JSONValue) -> String {
        (test.text("reason") ?? "failed")
            + (test.number("status").map { " (HTTP \($0))" } ?? "")
    }

    /// What a provider answered when it was asked with its saved key.
    static func tested(_ test: JSONValue) -> TestResult {
        guard test.flag("ok") else {
            return TestResult(
                isGood: false, words: "Connection test failed: \(refusal(test)).")
        }
        let provider = test.text("provider") ?? ""
        let key = provider == "coinbase" ? "" : " with the saved key"
        return TestResult(isGood: true, words: "Connection OK: \(provider) answered\(key).")
    }

    /// Where a price came from.
    static func source(_ source: String, _ values: Values) -> String {
        switch source {
        case "": Values.missing
        case "tiingo": "Tiingo"
        case "eodhd": "EODHD"
        case "manual": "Entered by hand"
        default: values.choice(.priceProvider, source)
        }
    }

    // MARK: Status

    /// The last run, its failure, and what has no fresh price: a line each.
    static func status(_ status: JSONValue, _ values: Values) -> [StatusLine] {
        var lines: [StatusLine] = []
        var run = "Last run: \(status.moment("last_run_at").map(values.time) ?? "never")."
        if let next = status.moment("next_run_at") { run += " Next run: \(values.time(next))." }
        lines.append(StatusLine(run))
        let latest = status.moment("last_fetched_at").map(values.time) ?? "none yet"
        lines.append(StatusLine("Latest price fetched: \(latest)."))
        if let failure = status["last_failure"], failure != .null {
            lines.append(
                StatusLine(
                    "Last failure: \(failure.text("symbol") ?? "?")\(detail(failure)) on "
                        + "\(values.time(failure.moment("at"))).", isProblem: true))
        }
        lines.append(StatusLine(symbols(status.list("symbols"))))
        let coins = status.list("symbols").filter { $0.text("kind") == "crypto" }
        if status.text("crypto_provider") ?? "none" == "none", !coins.isEmpty {
            let names = coins.compactMap { $0.text("symbol") }.joined(separator: ", ")
            lines.append(
                StatusLine(
                    "Crypto prices are off, so Purser fetches no price for \(names). Choose a "
                        + "provider under Crypto, or enter their prices by hand."))
        }
        return lines
    }

    private static func symbols(_ symbols: [JSONValue]) -> String {
        if symbols.isEmpty { return "Purser prices no symbol today." }
        func names(_ isListed: (JSONValue) -> Bool) -> String {
            symbols.filter(isListed).compactMap { $0.text("symbol") }.joined(separator: ", ")
        }
        let missing = names { $0.text("close") == nil }
        let stale = names { $0.flag("stale") && $0.text("close") != nil }
        let count = "Purser prices \(symbols.count) symbol\(symbols.count == 1 ? "" : "s")"
        if missing.isEmpty, stale.isEmpty { return "\(count), all current." }
        return "\(count)." + (stale.isEmpty ? "" : " Stale: \(stale).")
            + (missing.isEmpty ? "" : " No price: \(missing).")
    }
}

public struct StatusLine: Hashable, Sendable {
    public let words: String
    public let isProblem: Bool

    init(_ words: String, isProblem: Bool = false) {
        self.words = words
        self.isProblem = isProblem
    }
}

/// How a test of a provider ended.
public struct TestResult: Hashable, Sendable {
    public let isGood: Bool
    public let words: String
    /// What to know though it worked.
    public var warning: String? = nil
}

/// What performance is compared with.
public struct Benchmark: Hashable, Sendable, Identifiable {
    public let symbol: String
    public var id: String { symbol }

    public init(_ symbol: String) { self.symbol = symbol }

    public static let presets = ["SPY", "VTI", "VT", "BND", "QQQ"].map(Benchmark.init)
    /// The server takes no more.
    public static let most = 5

    /// `S&P 500 (SPY)`, or the symbol alone.
    public var name: String {
        let name: String? =
            switch symbol {
            case "SPY": "S&P 500"
            case "VTI": "Total US market"
            case "VT": "Total world"
            case "BND": "US bonds"
            case "QQQ": "Nasdaq-100"
            default: nil
            }
        return name.map { "\($0) (\(symbol))" } ?? symbol
    }
}

/// How one symbol is priced: its ticker at each provider, its type, and whether it is fetched.
public struct SymbolSetting: Hashable, Sendable, Identifiable {
    public let symbol: String
    public let isCrypto: Bool
    public let isSkipped: Bool
    let tickers: [String: String]
    public var id: String { symbol }

    init(_ setting: JSONValue) {
        symbol = setting.text("symbol") ?? ""
        isCrypto = setting.text("kind") == "crypto"
        isSkipped = setting.flag("skip_providers")
        var tickers: [String: String] = [:]
        for provider in ["tiingo", "eodhd", "coinbase"] {
            tickers[provider] = setting["aliases"]?.text(provider)
        }
        self.tickers = tickers
    }

    /// Its ticker at a provider, or the Coinbase pair it is asked as.
    public func ticker(_ provider: String) -> String? {
        if provider == "coinbase" {
            return isCrypto ? tickers[provider] ?? Self.pair(symbol) : nil
        }
        return tickers[provider]
    }

    /// The Coinbase pair of a symbol without one of its own.
    public static func pair(_ symbol: String) -> String {
        let key = symbol.cleaned.uppercased()
        return key.isEmpty || key.contains("-") ? key : "\(key)-USD"
    }

    /// The symbol's address. Nil for what is no ticker.
    static func path(_ symbol: String) -> String? {
        let symbol = symbol.cleaned
        guard !["", ".", ".."].contains(symbol), !symbol.contains(where: { "/\\".contains($0) })
        else { return nil }
        var plain = CharacterSet.alphanumerics
        plain.formIntersection(CharacterSet(charactersIn: "\u{0}"..."\u{7F}"))
        plain.insert(charactersIn: "-._*")
        return symbol.addingPercentEncoding(withAllowedCharacters: plain)
            .map { "/prices/symbols/\($0)" }
    }

    public static let tickerProblem = "Enter a valid ticker."
}

/// The sheet for one symbol's settings.
public struct SymbolForm: Hashable, Sendable {
    /// Nil for a new one.
    let edited: String?
    private let known: [SymbolSetting]
    public var symbol: String
    /// Nil leaves the type as the server has it.
    private var chosenCrypto: Bool?
    public var tiingo: String
    public var eodhd: String
    public var coinbase: String
    public var isSkipped: Bool
    public var dropsFetched = false

    public init(_ setting: SymbolSetting? = nil, known: [SymbolSetting] = []) {
        self.known = known
        edited = setting?.symbol
        symbol = setting?.symbol ?? ""
        chosenCrypto = setting?.isCrypto
        tiingo = setting?.tickers["tiingo"] ?? ""
        eodhd = setting?.tickers["eodhd"] ?? ""
        coinbase = setting?.tickers["coinbase"] ?? ""
        isSkipped = setting?.isSkipped ?? false
    }

    public var isNew: Bool { edited == nil }

    public var isCrypto: Bool {
        get {
            chosenCrypto
                ?? known.first { $0.symbol == symbol.cleaned.uppercased() }?.isCrypto ?? false
        }
        set { chosenCrypto = newValue }
    }

    public var problem: String? {
        SymbolSetting.path(symbol) == nil ? SymbolSetting.tickerProblem : nil
    }

    public var pairHelp: String {
        symbol.cleaned.isEmpty
            ? "A US dollar pair. Left empty, the symbol is asked as its own pair."
            : "Left empty, Purser asks for \(SymbolSetting.pair(symbol))."
    }

    /// The settings, then the removal of the prices already fetched when that was asked.
    var requests: [APIRequest] {
        guard let path = SymbolSetting.path(symbol) else { return [] }
        var body: [String: JSONValue] = [
            "skip_providers": .bool(isSkipped),
            "aliases": [
                "tiingo": .string(tiingo.cleaned), "eodhd": .string(eodhd.cleaned),
                "coinbase": .string(coinbase.cleaned),
            ],
        ]
        if let chosenCrypto { body["kind"] = chosenCrypto ? "crypto" : "security" }
        let save = APIRequest.json("PUT", path, .object(body))
        guard isSkipped, dropsFetched else { return [save] }
        return [save, APIRequest(method: "DELETE", path: "\(path)/provider-closes")]
    }

    static func dropped(_ answer: JSONValue) -> String {
        let count = answer.number("dropped") ?? 0
        return "Removed \(count) fetched \(count == 1 ? "price" : "prices") of "
            + "\(answer.text("symbol") ?? "")."
    }
}
