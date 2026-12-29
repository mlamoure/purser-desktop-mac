import Foundation
import Observation

/// What the server's settings say of prices.
public struct PriceSettings: Hashable, Sendable {
    public let provider: String
    public let fallback: String
    public let crypto: String
    public let hasKey: Bool
    public let hasFallbackKey: Bool
    public let staleDays: Int
    public let benchmarks: [Benchmark]
    /// The fund of each asset class. Empty for a class without one.
    public let classes: [String: String]

    init(_ config: ServerConfig) {
        let values = config.values
        provider = values.text("price_provider") ?? "none"
        fallback = values.text("price_fallback_provider") ?? "none"
        crypto = values.text("price_crypto_provider") ?? "none"
        hasKey = config.answer.flag("price_api_key_set")
        hasFallbackKey = config.answer.flag("price_fallback_api_key_set")
        staleDays = values.number("price_stale_days") ?? 7
        benchmarks = values.texts("price_benchmarks").map(Benchmark.init)
        classes = Dictionary(
            uniqueKeysWithValues: Self.classNames.map {
                ($0, values["price_class_benchmarks"]?.text($0) ?? "")
            })
    }

    public static let classNames = [
        "us_stocks", "international_stocks", "bonds", "cash", "real_estate", "commodities",
        "crypto", "other",
    ]
}

/// The sheet for the providers of stock and fund prices, whose keys only work with them.
public struct StockProviderForm: Hashable, Sendable, Redacted {
    let saved: PriceSettings
    public var provider: String {
        didSet {
            guard provider != oldValue else { return }
            // What was typed for one provider is never sent to another.
            key = ""
            if provider == fallback { fallback = "none" }
        }
    }
    public var key = ""
    public var fallback: String {
        didSet { if fallback != oldValue { fallbackKey = "" } }
    }
    public var fallbackKey = ""

    init(_ saved: PriceSettings) {
        self.saved = saved
        provider = saved.provider
        fallback = saved.fallback
    }

    /// A key is the provider's own, so another provider has none yet.
    public var hasKey: Bool { saved.hasKey && provider == saved.provider }
    public var hasFallbackKey: Bool { saved.hasFallbackKey && fallback == saved.fallback }
    public var fallbacks: [String] {
        PriceProvider.stocks.filter { $0 == "none" || $0 != provider }
    }

    /// What a test asks: the typed key, or the saved one.
    func test(fallback isFallback: Bool) -> JSONValue {
        let provider = isFallback ? fallback : self.provider
        let key = (isFallback ? fallbackKey : key).cleaned
        return key.isEmpty
            ? ["provider": .string(provider)]
            : ["provider": .string(provider), "api_key": .string(key)]
    }

    /// Which can be tested: one with a key, typed or saved.
    public func canTest(fallback isFallback: Bool) -> Bool {
        if provider == "none" { return false }
        return isFallback
            ? fallback != "none" && (hasFallbackKey || !fallbackKey.cleaned.isEmpty)
            : hasKey || !key.cleaned.isEmpty
    }

    /// The new keys, each to be tested before anything is saved.
    var newKeys: [(what: String, test: JSONValue)] {
        guard provider != "none" else { return [] }
        var keys: [(String, JSONValue)] = []
        if !key.cleaned.isEmpty { keys.append(("The key", test(fallback: false))) }
        if fallback != "none", !fallbackKey.cleaned.isEmpty {
            keys.append(("The fallback key", test(fallback: true)))
        }
        return keys
    }

    var changes: JSONValue {
        var body: [String: JSONValue] = ["price_provider": .string(provider)]
        let fallback = provider == "none" ? "none" : fallback
        if fallback != saved.fallback { body["price_fallback_provider"] = .string(fallback) }
        if provider != "none", !key.cleaned.isEmpty {
            body["price_api_key"] = .string(key.cleaned)
        }
        if fallback != "none", !fallbackKey.cleaned.isEmpty {
            body["price_fallback_api_key"] = .string(fallbackKey.cleaned)
        }
        return .object(body)
    }
}

/// A key the provider refused. Nothing was saved.
public struct RefusedKey: LocalizedError, Hashable {
    let words: String
    public var errorDescription: String? { words }
}

/// The Market Data pane without a window.
@MainActor @Observable public final class MarketModel {
    public private(set) var status: [StatusLine] = []
    /// Each class's fund with its latest close, where a target needs it.
    public private(set) var classPrices: [String] = []
    public private(set) var symbols: [SymbolSetting] = []
    public private(set) var hasRead = false
    public private(set) var failure: ErrorWords?
    /// Nil for a member, and until it is read.
    public private(set) var settings: PriceSettings?
    /// What the last Fetch Now did.
    public private(set) var fetched: String?
    public private(set) var isFetching = false
    public let isAdministrator: Bool
    public let canWrite: Bool

    @ObservationIgnored private let server: SettingsServer
    @ObservationIgnored private var watches: [Watch] = []

    public convenience init?(session: AppSession) {
        guard let server = SettingsServer(session) else { return nil }
        self.init(server)
    }

    init(_ server: SettingsServer) {
        self.server = server
        isAdministrator = server.isAdministrator
        canWrite = server.canWrite
        watches = [
            server.watch("/prices/status") { [weak self] result in
                switch result {
                case .success(let answer): self?.take(answer)
                case .failure(let error): self?.failure = ErrorWords(error)
                }
            },
            server.watch("/prices/symbols") { [weak self] in
                if let answer = try? $0.get() {
                    self?.symbols = answer.elements.map(SymbolSetting.init)
                }
            },
        ]
        guard isAdministrator else { return }
        watches.append(
            server.watch("/config") { [weak self] in
                if let answer = try? $0.get() { self?.take(config: answer) }
            })
    }

    public var values: Values { server.values }

    private func take(_ answer: JSONValue) {
        hasRead = true
        failure = nil
        status = PriceWords.status(answer, values)
        classPrices = answer.list("class_benchmarks").map { fund in
            let name = values.choice(.assetClass, fund.text("class") ?? "")
            let close = fund.day("price_as_of").map { "latest close \(values.day($0))" }
            return "\(name): \(fund.text("symbol") ?? ""), \(close ?? "no close yet")"
                + (fund.flag("price_only") ? " (price only)" : "")
                + (fund.flag("in_use") ? " · in a target" : "")
        }
    }

    private func take(config answer: JSONValue) {
        let new = PriceSettings(ServerConfig(answer))
        if new != settings { settings = new }
    }

    public func pause() {
        for watch in watches { watch.pause() }
    }
    public func resume() {
        for watch in watches { watch.resume() }
    }

    // MARK: Changing

    private func save(_ changes: JSONValue) async throws {
        take(config: try await server.write(ServerConfig.change(changes)))
    }

    public func save(staleDays: Int) async throws {
        try await save(["price_stale_days": .number(Decimal(staleDays))])
    }

    public func save(benchmarks: [Benchmark]) async throws {
        try await save(["price_benchmarks": .array(benchmarks.map { .string($0.symbol) })])
    }

    /// Changes one class's fund. The server takes the classes whole.
    public func save(fund: String, of name: String) async throws {
        guard var classes = settings?.classes else { return }
        classes[name] = fund.cleaned.uppercased()
        try await save(["price_class_benchmarks": .object(classes.mapValues(JSONValue.string))])
    }

    public func restoreClasses() async throws {
        take(
            config: try await server.write(
                APIRequest(method: "DELETE", path: "/config/price_class_benchmarks")))
    }

    public func save(crypto: String) async throws {
        try await save(["price_crypto_provider": .string(crypto)])
    }

    // MARK: Providers

    public func stockForm() -> StockProviderForm? { settings.map(StockProviderForm.init) }

    public func test(_ form: StockProviderForm, fallback: Bool = false) async throws -> TestResult {
        try await test(form.test(fallback: fallback))
    }

    /// Coinbase takes no key.
    public func testCrypto() async throws -> TestResult { try await test(["provider": "coinbase"]) }

    private func test(_ body: JSONValue) async throws -> TestResult {
        let answer = try await ask(testing: body)
        if answer.flag("ok"), body["api_key"] != nil {
            return TestResult(
                isGood: true, words: "Connection OK: \(answer.text("provider") ?? "") answered.")
        }
        return PriceWords.tested(answer)
    }

    /// Asks the provider with a key. What it answers is told without the key.
    private func ask(testing body: JSONValue) async throws -> JSONValue {
        let key = body.text("api_key") ?? ""
        let answer = try await server.hiding([key]) {
            try await server.ask(.json("POST", "/prices/test", body))
        }
        guard let reason = answer.text("reason") else { return answer }
        return answer.with(["reason": .string(reason.hiding(key))])
    }

    /// Tests each new key and saves only when all of them pass.
    public func save(_ form: StockProviderForm) async throws {
        for (what, body) in form.newKeys {
            let answer = try await ask(testing: body)
            guard answer.flag("ok") else {
                throw RefusedKey(
                    words: "\(what) was not saved: the test failed, "
                        + "\(PriceWords.refusal(answer)).")
            }
        }
        try await server.hiding([form.key.cleaned, form.fallbackKey.cleaned]) {
            try await save(form.changes)
        }
    }

    public func fetchNow() async throws {
        guard !isFetching else { return }
        isFetching = true
        fetched = nil
        defer { isFetching = false }
        fetched = PriceWords.fetched(
            try await server.write(APIRequest(method: "POST", path: "/prices/fetch")), values)
    }

    // MARK: Symbols

    /// Returns what was removed along with it.
    public func save(_ form: SymbolForm) async throws -> String? {
        var dropped: String?
        for request in form.requests {
            let answer = try await server.write(request)
            if request.method == "DELETE" { dropped = SymbolForm.dropped(answer) }
        }
        return dropped
    }

    public func remove(_ setting: SymbolSetting) async throws {
        guard let path = SymbolSetting.path(setting.symbol) else { return }
        try await server.write(APIRequest(method: "DELETE", path: path))
    }
}
