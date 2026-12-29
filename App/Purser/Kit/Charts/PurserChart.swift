import PurserKit
import SwiftUI

/// One of the server's charts with its figures and its range buttons, kept up to date.
struct PurserChart: View {
    @Binding var request: ChartRequest
    let reads: Reads
    let values: Values
    /// Lower, with its figures in one line, for a page with a table under the chart.
    let compact: Bool
    /// A closed account has no forecast to choose.
    let offersForecast: Bool
    let onOpen: (ChartTarget) -> Void
    /// The page's own command in the chart's menu, under the ranges.
    var command: (title: String, run: () -> Void)?

    @State private var loader = ChartLoader()
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    init(
        _ request: Binding<ChartRequest>, reads: Reads, values: Values, compact: Bool = false,
        offersForecast: Bool = true, onOpen: @escaping (ChartTarget) -> Void
    ) {
        _request = request
        self.reads = reads
        self.values = values
        self.compact = compact
        self.offersForecast = offersForecast
        self.onOpen = onOpen
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let problem = loader.problem {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                    Button("Try Again") { loader.tryAgain() }.controlSize(.small)
                }
            }
            if let model = loader.model {
                VStack(alignment: .leading, spacing: 10) {
                    if !model.tiles.isEmpty {
                        if compact {
                            ChartFigures(tiles: model.tiles)
                        } else {
                            ChartTiles(tiles: model.tiles)
                        }
                    }
                    ChartPlot(
                        model: model,
                        height: compact ? ChartPlot.compactHeight : ChartPlot.fullHeight,
                        onOpen: onOpen)
                }
                .opacity(loader.isStale ? 0.45 : 1)
                .animation(reducesMotion ? nil : .easeOut(duration: 0.15), value: loader.isStale)
            } else if loader.isLoading {
                ProgressView().controlSize(.small)
                    .frame(
                        maxWidth: .infinity,
                        minHeight: compact ? ChartPlot.compactHeight : ChartPlot.fullHeight)
            }
        }
        .contextMenu {
            ranges(.inline)
            if let command {
                Divider()
                Button(command.title, action: command.run)
            }
        }
        .environment(\.values, values)
        .onAppear { loader.isPaused = false }
        .onDisappear { loader.isPaused = true }
        .onChange(of: request, initial: true) {
            loader.load(request, reads: reads, values: values)
        }
    }

    private enum Form { case segmented, menu, inline }

    @ViewBuilder private var header: some View {
        if let model = loader.model {
            let title = HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(model.title).font(.headline)
                if let detail = model.titleDetail {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .fixedSize()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    title
                    Spacer(minLength: 0)
                    ranges(.segmented)
                }
                HStack(spacing: 16) {
                    title
                    Spacer(minLength: 0)
                    ranges(.menu)
                }
            }
        }
    }

    /// The window chosen, at once; else the one the server answered with.
    private var history: Binding<String> {
        Binding {
            loader.isStale
                ? request.history ?? "" : loader.model?.range ?? request.history ?? ""
        } set: {
            request.history = $0
        }
    }

    private var isBalance: Bool {
        if case .balance = request { true } else { false }
    }

    @ViewBuilder private func ranges(_ form: Form) -> some View {
        if let offered = loader.model?.ranges, !offered.isEmpty {
            picker(form, "History", selection: history) {
                ForEach(offered, id: \.self) { range in
                    Text(
                        form == .segmented
                            ? values.chartRange(range) : values.chartRangeInWords(range)
                    )
                    .tag(range)
                }
            }
        }
        if isBalance, offersForecast {
            picker(form, "Forecast", selection: $request.forecast) {
                ForEach(ChartRequest.forecastLengths, id: \.self) { days in
                    Text(
                        form == .segmented
                            ? values.forecastLength(days) : values.forecastLengthInWords(days)
                    )
                    .tag(days)
                }
            }
        }
    }

    @ViewBuilder private func picker<Value: Hashable>(
        _ form: Form, _ title: String, selection: Binding<Value>,
        @ViewBuilder options: () -> some View
    ) -> some View {
        let picker = Picker(title, selection: selection, content: options)
        switch form {
        case .segmented: picker.pickerStyle(.segmented).controlSize(.small).fixedSize()
        case .menu: picker.pickerStyle(.menu).controlSize(.small).fixedSize()
        case .inline: picker.pickerStyle(.inline)
        }
    }
}
