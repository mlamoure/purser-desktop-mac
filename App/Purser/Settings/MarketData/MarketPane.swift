import AppKit
import PurserKit
import SwiftUI

/// The Market Data pane: who is asked for prices, what performance is compared with, and the
/// symbols that need a setting of their own.
@Observable final class MarketPane: PaneHandling {
    enum Part: String, CaseIterable {
        case prices = "Prices"
        case benchmarks = "Benchmarks"
        case symbols = "Symbols"
    }

    let model: MarketModel
    let work = PaneWork()
    var part = Part.prices
    var selection: SymbolSetting? { list.selected.row }
    /// The selected benchmark's symbol.
    var benchmark: String?

    @ObservationIgnored let session: AppSession
    @ObservationIgnored let list: PaneTable<SymbolSetting>
    var table: TableController<SymbolSetting> { list.table }

    static func make(_ session: AppSession) -> NSViewController {
        SettingsPaneController(session, height: 600) {
            MarketModel(session: session).map { MarketPane($0, session) }
        } content: {
            MarketView(pane: $0)
        }
    }

    init(_ model: MarketModel, _ session: AppSession) {
        self.model = model
        self.session = session
        list = PaneTable(
            name: "settings.symbols", label: "Symbols", defaults: session.preferences,
            columns: Self.columns, words: ("symbol", "symbols"),
            empty: "No symbol has a setting of its own.")
        table.typeSelect = { $0.symbol }
        table.spoken = { setting in
            var words = [setting.symbol + (setting.isCrypto ? ", crypto" : "")]
            for (id, name) in [
                ("tiingo", "Tiingo ticker"), ("eodhd", "EODHD ticker"),
                ("coinbase", "Coinbase pair"),
            ] {
                if let ticker = setting.ticker(id) { words.append("\(name) \(ticker)") }
            }
            words.append(setting.isSkipped ? "not fetched" : "fetched")
            return words.joined(separator: ", ")
        }
        table.onOpen = { [weak self] in self?.edit($0) }
        table.rowMenu = { [weak self] in self?.menu(for: $0) }
        work.follow {
            _ = (model.symbols, model.hasRead)
        } fill: { [weak self] in
            self?.fill()
        }
    }

    func resume() { model.resume() }
    func pause() { model.pause() }

    /// The parts this person has. The benchmarks are an administrator's to choose.
    var parts: [Part] { model.isAdministrator ? Part.allCases : [.prices, .symbols] }

    // MARK: Symbols

    private static var columns: [TableColumn<SymbolSetting>] {
        func ticker(_ id: String, _ title: String) -> TableColumn<SymbolSetting> {
            var column = TableColumn<SymbolSetting>(id, title) {
                CellContent($0.ticker(id) ?? Values.missing)
            }
            column.width = 130
            return column
        }
        var symbol = TableColumn<SymbolSetting>("symbol", "Symbol") {
            CellContent($0.symbol, secondary: $0.isCrypto ? "crypto" : nil)
        }
        symbol.width = 140
        var fetched = TableColumn<SymbolSetting>("fetched", "Fetched") {
            CellContent($0.isSkipped ? "no" : "yes")
        }
        fetched.width = 70
        return [
            symbol, ticker("tiingo", "Tiingo Ticker"), ticker("eodhd", "EODHD Ticker"),
            ticker("coinbase", "Coinbase Pair"), fetched,
        ]
    }

    func fill() {
        if model.hasRead || !model.symbols.isEmpty { list.show(model.symbols) }
    }

    private func menu(for settings: [SymbolSetting]) -> NSMenu? {
        guard model.canWrite, let setting = settings.first else { return nil }
        let menu = NSMenu()
        menu.addItem(
            PaneMenuItem("Edit…", isOn: !work.isBusy) { [weak self] in self?.edit(setting) })
        menu.addItem(.separator())
        menu.addItem(
            PaneMenuItem("Remove…", isOn: !work.isBusy) { [weak self] in self?.remove(setting) })
        return menu
    }

    func edit(_ setting: SymbolSetting?) {
        guard model.canWrite, let window = work.window else { return }
        SymbolSheet(form: SymbolForm(setting, known: model.symbols)) { [model, work] form in
            var dropped: String?
            try await work.commit { dropped = try await model.save(form) }
            work.say(dropped)
        }
        .environment(\.values, session.values)
        .present(in: window)
    }

    func canRemove(_ setting: SymbolSetting?) -> Bool {
        model.canWrite && !work.isBusy && setting != nil
    }

    func remove(_ setting: SymbolSetting?) {
        guard canRemove(setting), let setting else { return }
        work.ask(
            "Remove the settings of \(setting.symbol)?", detail: nil, action: "Remove"
        ) { [model, work] in
            work.run("The settings of \(setting.symbol) could not be removed.") {
                try await model.remove(setting)
                return nil
            }
        }
    }

    // MARK: Commands

    func canPerform(_ command: CommandID) -> Bool {
        guard command == .delete else { return false }
        switch part {
        case .prices: return false
        case .benchmarks: return canRemoveBenchmark
        case .symbols: return canRemove(selection)
        }
    }

    func perform(_ command: CommandID) {
        guard command == .delete else { return }
        if part == .benchmarks { removeBenchmark() } else { remove(selection) }
    }

    // MARK: Benchmarks

    var benchmarks: [Benchmark] { model.settings?.benchmarks ?? [] }

    var canAddBenchmark: Bool { !work.isBusy && benchmarks.count < Benchmark.most }
    var canRemoveBenchmark: Bool {
        !work.isBusy && benchmarks.contains { $0.symbol == benchmark }
    }
    var canMakeDefault: Bool { canRemoveBenchmark && benchmarks.first?.symbol != benchmark }

    func addBenchmark(_ symbol: String) {
        let new = Benchmark(symbol.trimmingCharacters(in: .whitespaces).uppercased())
        guard canAddBenchmark, !new.symbol.isEmpty, !benchmarks.contains(new) else { return }
        save(benchmarks + [new], selecting: new.symbol)
    }

    func removeBenchmark() {
        guard canRemoveBenchmark else { return }
        save(benchmarks.filter { $0.symbol != benchmark }, selecting: nil)
    }

    func makeDefault(_ symbol: String?) {
        guard !work.isBusy, let new = benchmarks.first(where: { $0.symbol == symbol }) else {
            return
        }
        save([new] + benchmarks.filter { $0 != new }, selecting: new.symbol)
    }

    func moveBenchmarks(_ places: IndexSet, _ place: Int) {
        guard !work.isBusy else { return }
        var list = benchmarks
        list.move(fromOffsets: places, toOffset: place)
        if list != benchmarks { save(list, selecting: benchmark) }
    }

    private func save(_ list: [Benchmark], selecting symbol: String?) {
        work.run("The benchmarks could not be saved.") { [weak self, model] in
            try await model.save(benchmarks: list)
            self?.benchmark = symbol
            return nil
        }
    }

    func save(fund: String, of name: String) async throws -> String? {
        try await work.commit { [model] in try await model.save(fund: fund, of: name) }
        return nil
    }

    func restoreClasses() {
        work.run("The defaults could not be restored.") { [model] in
            try await model.restoreClasses()
            return nil
        }
    }

    // MARK: Prices

    func save(staleDays: String) async throws -> String? {
        let text = staleDays.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }),
            let days = Int(text), PriceWords.staleDays.contains(days)
        else { return PriceWords.staleProblem }
        try await work.commit { [model] in try await model.save(staleDays: days) }
        return nil
    }

    func fetchNow() {
        work.run("Prices could not be fetched.") { [model] in
            try await model.fetchNow()
            return model.fetched
        }
    }

    func showStocks() {
        guard let window = work.window, let form = model.stockForm() else { return }
        StockProviderSheet(form: form, model: model, work: work)
            .environment(\.values, session.values)
            .presentPrivately("Stocks and Funds", in: window)
    }

    func showCrypto() {
        guard let window = work.window, let settings = model.settings else { return }
        CryptoProviderSheet(
            saved: settings.crypto, provider: settings.crypto, model: model, work: work
        )
        .environment(\.values, session.values)
        .present(in: window)
    }
}
