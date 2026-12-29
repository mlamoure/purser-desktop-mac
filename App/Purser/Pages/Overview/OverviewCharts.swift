import PurserKit
import SwiftUI

/// Net worth over the range this Mac remembers, with what it is made of beside it.
struct NetWorthGroup: View {
    let model: OverviewModel
    let reads: Reads

    @AppStorage("overview.netWorthRange") private var range = "1y"
    @State private var loader = ChartLoader()
    @Environment(\.values) private var values
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        OverviewGroup(title: "Net worth") {
            ViewThatFits(in: .horizontal) {
                rangePicker(inMenu: false).pickerStyle(.segmented).fixedSize()
                rangePicker(inMenu: true).pickerStyle(.menu).fixedSize()
            }
            .controlSize(.small)
        } content: {
            if let problem = loader.problem {
                ProblemLine(problem: problem) { loader.tryAgain() }
            }
            if let chart = loader.model {
                shown(chart)
                    .opacity(loader.isStale ? 0.45 : 1)
                    .animation(
                        reducesMotion ? nil : .easeOut(duration: 0.15), value: loader.isStale)
            } else if loader.isLoading {
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: ChartPlot.compactHeight)
            }
        }
        .contextMenu { rangePicker(inMenu: true).pickerStyle(.inline) }
        .onAppear { loader.isPaused = false }
        .onDisappear { loader.isPaused = true }
        .onChange(of: Asked(range: range, locale: values.locale), initial: true) {
            loader.load(.netWorth(range: range), reads: reads, values: values)
        }
    }

    private struct Asked: Equatable {
        let range: String
        let locale: Locale
    }

    /// The range chosen, at once; else the one the server answered with, when it has less history.
    private var chosen: Binding<String> {
        Binding {
            loader.isStale ? range : loader.model?.range ?? range
        } set: {
            range = $0
        }
    }

    private func rangePicker(inMenu: Bool) -> some View {
        Picker("History", selection: chosen) {
            ForEach(loader.model?.ranges ?? [], id: \.self) { range in
                Text(inMenu ? values.chartRangeInWords(range) : values.chartRange(range))
                    .tag(range)
            }
        }
        .labelsHidden()
        .opacity(loader.model?.ranges.isEmpty == false ? 1 : 0)
    }

    @ViewBuilder private func shown(_ chart: any ChartModel) -> some View {
        if let total = chart.tiles.first {
            VStack(alignment: .leading, spacing: 2) {
                Text(total.value).font(.largeTitle.weight(.semibold)).monospacedDigit()
                if let detail = total.detail {
                    Text(detail).monospacedDigit().foregroundStyle(total.detailTone.wordColor)
                }
            }
            .accessibilityElement(children: .combine)
        }
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 24) {
                plot(chart).frame(minWidth: 420)
                VStack(alignment: .leading, spacing: 12) { parts(chart) }.fixedSize()
            }
            VStack(alignment: .leading, spacing: 12) {
                plot(chart)
                FlowLayout(spacing: 28, lineSpacing: 10) { parts(chart) }
            }
        }
        if let problem = model.unvested.problem {
            ProblemLine(problem: problem) { model.tryAgain(.unvested) }
        }
    }

    private func plot(_ chart: any ChartModel) -> some View {
        // A day of net worth has no page of its own to open.
        ChartPlot(model: chart, height: ChartPlot.compactHeight) { _ in }
    }

    @ViewBuilder private func parts(_ chart: any ChartModel) -> some View {
        ForEach(chart.tiles.dropFirst(), id: \.label) { FigureView(tile: $0) }
        if let stock = model.unvested.value ?? nil { UnvestedFigure(stock: stock) }
    }
}

/// A figure with its name over it.
private struct FigureView: View {
    let tile: ChartTile
    /// The tile's second line is left out where another line already says it.
    var showsDetail = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(tile.label).font(.subheadline).foregroundStyle(.secondary)
            Text(tile.value).font(.title3.weight(.semibold)).monospacedDigit()
                .foregroundStyle(tile.tone.wordColor)
            if showsDetail, let detail = tile.detail {
                Text(detail).font(.subheadline).monospacedDigit()
                    .foregroundStyle(tile.detailTone.wordColor)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// Net worth with every award vested, and how that was worked out in a popover.
private struct UnvestedFigure: View {
    let stock: UnvestedStock

    @State private var isExplained = false
    @Environment(\.values) private var values

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text("Including unvested").font(.subheadline).foregroundStyle(.secondary)
                Button("About Unvested Stock", systemImage: "info.circle") { isExplained = true }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).controlSize(.small)
                    .popover(isPresented: $isExplained, arrowEdge: .bottom) { explanation }
            }
            Text(money(stock.netWorth)).font(.title3.weight(.semibold)).monospacedDigit()
                .accessibilityLabel("Including unvested, \(money(stock.netWorth))")
            ForEach(stock.warnings, id: \.self) {
                Text($0).font(.subheadline).foregroundStyle(.readableOrange)
            }
        }
        .fixedSize()
    }

    private func money(_ money: Money?) -> String { values.money(money, currency: "USD") }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(stock.summary).fontWeight(.semibold)
            Text("Assets including unvested: \(money(stock.assets))")
            ForEach(stock.details, id: \.self) { Text($0).foregroundStyle(.secondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 320, alignment: .leading)
        .padding(16)
    }
}

/// The month so far: its total, the five largest categories and the rest, and what is left over.
struct SpendingGroup: View {
    let model: OverviewModel
    let reads: Reads
    let today: LedgerDay?
    let links: OverviewLinks

    @State private var loader = ChartLoader()
    @Environment(\.values) private var values

    private var title: String {
        today.map { "Spending in \(values.month($0, year: false))" } ?? "Spending this month"
    }

    var body: some View {
        OverviewGroup(title: title) {
            Button("Spending Report") { links.go(.spending) }.buttonStyle(.link)
        } content: {
            if let problem = loader.problem {
                ProblemLine(problem: problem) { loader.tryAgain() }
            }
            if let chart = loader.model {
                shown(chart)
            } else if loader.isLoading {
                QuietLine(text: "Loading spending…")
            }
            if let problem = model.budget.problem {
                ProblemLine(problem: problem) { model.tryAgain(.budget) }
            }
        }
        .onAppear { loader.isPaused = false }
        .onDisappear { loader.isPaused = true }
        .onChange(of: Asked(today: today, locale: values.locale), initial: true) {
            guard let today else { return }
            loader.load(.spendingThisMonth(today: today), reads: reads, values: values)
        }
    }

    private struct Asked: Equatable {
        let today: LedgerDay?
        let locale: Locale
    }

    @ViewBuilder private func shown(_ chart: any ChartModel) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let total = chart.tiles.first(where: { $0.label == "Spending" }) {
                Text(total.value).font(.title.weight(.semibold)).monospacedDigit()
            }
            if let line = model.budget.value ?? nil {
                Text(
                    "\(line.start)\(Text(line.rest).foregroundStyle(line.isOver ? .readableRed : .secondary))"
                )
                .monospacedDigit().foregroundStyle(.secondary)
                .accessibilityIdentifier("overview.budget")
            }
        }
        .accessibilityElement(children: .combine)
        if chart.steps.isEmpty {
            QuietLine(text: "No spending yet this month.")
        } else {
            ChartPlot(model: chart) { links.open($0) }
                .padding(.horizontal, -6)
        }
        Divider()
        FlowLayout(spacing: 28, lineSpacing: 10) {
            ForEach(chart.tiles, id: \.label) { FigureView(tile: $0) }
        }
    }
}
