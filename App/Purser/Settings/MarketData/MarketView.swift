import PurserKit
import SwiftUI

struct MarketView: View {
    @Bindable var pane: MarketPane
    @Environment(\.values) private var values

    private var model: MarketModel { pane.model }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Show", selection: $pane.part) {
                ForEach(pane.parts, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .frame(maxWidth: .infinity)
            switch pane.part {
            case .prices: prices
            case .benchmarks: BenchmarksView(pane: pane)
            case .symbols: symbols
            }
        }
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: Prices

    private var prices: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingHelp(PriceWords.scope)
            if let settings = model.settings {
                Form {
                    provider(
                        "Stocks and funds", settings.provider, PriceWords.stocksHelp,
                        key: settings.provider == "none" ? nil : settings.hasKey,
                        fallback: settings.fallback, change: pane.showStocks)
                    provider(
                        "Crypto", settings.crypto, PriceWords.cryptoHelp, key: nil,
                        fallback: "none", change: pane.showCrypto)
                    LabeledContent("Stale after") {
                        VStack(alignment: .leading, spacing: 3) {
                            AppliedField(
                                label: "Stale after", value: String(settings.staleDays),
                                width: 48, unit: "days", save: pane.save(staleDays:))
                            SettingHelp("For every holding, coins included.")
                        }
                    }
                }
                .formStyle(.columns)
                .environment(\.settingHelpWidth, 550)
                Divider()
            }
            status
        }
    }

    private func provider(
        _ title: String, _ id: String, _ help: String, key: Bool?, fallback: String,
        change: @escaping () -> Void
    ) -> some View {
        LabeledContent(title) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(id == "none" ? "Off" : values.choice(.priceProvider, id))
                    if let key {
                        Text("API key: \(key ? "set" : "not set")").foregroundStyle(.secondary)
                    }
                    Button("Change…", action: change).accessibilityLabel("Change \(title)…")
                }
                if fallback != "none" {
                    Text(
                        verbatim: "Fallback provider: "
                            + values.choice(.priceProvider, fallback))
                }
                SettingHelp(help)
            }
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let failure = model.failure, !model.hasRead { FailureView(words: failure) }
            ForEach(model.status, id: \.self) { line in
                if line.isProblem {
                    ProblemText(line.words)
                } else {
                    Text(line.words)
                }
            }
            if !model.classPrices.isEmpty {
                Text("Class ETFs of Your target mix:").padding(.top, 4)
                ForEach(model.classPrices, id: \.self) {
                    Text(verbatim: "• \($0)").accessibilityLabel($0)
                }
            }
            if model.isAdministrator {
                HStack(alignment: .firstTextBaseline) {
                    Button("Fetch Now", action: pane.fetchNow).disabled(pane.work.isBusy)
                    if model.isFetching {
                        ProgressView().controlSize(.small).accessibilityLabel("Fetching")
                    } else if let fetched = model.fetched {
                        Text(fetched)
                    }
                }
                .padding(.top, 4)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Symbols

    private var symbols: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingHelp(PriceWords.symbolsHelp)
            PaneTableView(table: pane.list, rows: nil, problem: nil, height: nil)
            HStack {
                if model.canWrite {
                    ListButtons(
                        add: ("New Symbol Setting", !pane.work.isBusy, { pane.edit(nil) }),
                        remove: (
                            "Remove Symbol Setting", pane.canRemove(pane.selection),
                            { pane.remove(pane.selection) }
                        ))
                    Button("Edit…") { pane.edit(pane.selection) }.disabled(pane.selection == nil)
                }
                if let note = pane.work.note { Text(note) }
            }
        }
    }
}

/// What performance is compared with, and the fund that stands for each asset class.
private struct BenchmarksView: View {
    @Bindable var pane: MarketPane
    @State private var isAdding = false
    @Environment(\.values) private var values

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingHelp(PriceWords.benchmarksHelp)
            list
            HStack {
                ListButtons(
                    add: ("Add a Benchmark", pane.canAddBenchmark, { isAdding = true }),
                    remove: ("Remove Benchmark", pane.canRemoveBenchmark, pane.removeBenchmark)
                )
                .popover(isPresented: $isAdding, arrowEdge: .bottom) {
                    AddBenchmark(taken: pane.benchmarks) { symbol in
                        isAdding = false
                        pane.addBenchmark(symbol)
                    }
                }
                Button("Make Default") { pane.makeDefault(pane.benchmark) }
                    .disabled(!pane.canMakeDefault)
            }
            Divider()
            classes
        }
    }

    private var list: some View {
        List(selection: $pane.benchmark) {
            ForEach(pane.benchmarks) { benchmark in
                let isDefault = benchmark == pane.benchmarks.first
                HStack {
                    Text(benchmark.name)
                    Spacer()
                    if isDefault { Text("default").foregroundStyle(.secondary) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(benchmark.name + (isDefault ? ", default" : ""))
                .accessibilityAddTraits(.isStaticText)
                .contextMenu {
                    Button("Make Default") { pane.makeDefault(benchmark.symbol) }
                        .disabled(isDefault)
                }
            }
            .onMove(perform: pane.moveBenchmarks)
        }
        .listStyle(.bordered)
        .accessibilityLabel("Benchmarks")
        .frame(height: 132)
        .overlay {
            if pane.benchmarks.isEmpty {
                Text("No benchmark: performance is compared with nothing.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var classes: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Class ETFs").font(.headline).accessibilityAddTraits(.isHeader)
            SettingHelp(PriceWords.classesHelp)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                let names = PriceSettings.classNames
                ForEach(0..<(names.count + 1) / 2, id: \.self) { row in
                    GridRow {
                        field(names[row * 2])
                        if row * 2 + 1 < names.count { field(names[row * 2 + 1]) }
                    }
                }
            }
            Button("Restore Defaults", action: pane.restoreClasses).disabled(pane.work.isBusy)
        }
    }

    @ViewBuilder private func field(_ name: String) -> some View {
        let title = values.choice(.assetClass, name)
        Text(title).gridColumnAlignment(.trailing).accessibilityHidden(true)
        AppliedField(
            label: title, value: pane.model.settings?.classes[name] ?? "", width: 90
        ) {
            try await pane.save(fund: $0, of: name)
        }
        .padding(.trailing, 24)
    }
}

/// The usual benchmarks, and a field for any other symbol.
private struct AddBenchmark: View {
    let taken: [Benchmark]
    let add: (String) -> Void
    @State private var symbol = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Benchmark.presets.filter { !taken.contains($0) }) { preset in
                Button(preset.name) { add(preset.symbol) }
            }
            HStack {
                TextField("Another symbol", text: $symbol, prompt: Text("GSPC.INDX"))
                    .frame(width: 130)
                    .accessibilityLabel("Another symbol")
                    .onSubmit { add(symbol) }
                Button("Add") { add(symbol) }
                    .disabled(symbol.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(14)
    }
}
