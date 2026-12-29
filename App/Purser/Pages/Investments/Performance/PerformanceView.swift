import PurserKit
import SwiftUI

/// How investments did over a period: quiet groups on the window's background.
struct PerformanceView: View {
    struct Actions {
        let ask: (CommandID, AgentAnchor) -> Void
        let go: (PerformanceNotice.Place) -> Void
    }

    @Bindable var model: PerformanceModel
    let steps: AnalysisList<StepColumn>
    let breakdown: AnalysisList<BreakdownColumn>
    let session: AppSession
    let actions: Actions

    var body: some View {
        AnalysisPage(identifier: "performance", session: session, isEmpty: model.accounts.isEmpty) {
            VStack(alignment: .leading, spacing: 10) {
                // In the smallest window the days are under the period.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        period
                        Spacer(minLength: 0)
                        days
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        period
                        days
                    }
                }
                comparison
            }
            if let problem = model.problem {
                ProblemLine(problem: problem, tryAgain: model.tryAgain)
            }
            if model.hasRead {
                figures
                chart
                OverviewGroup(title: "Where the change came from") {
                } content: {
                    AnalysisTable(list: steps, rows: model.steps).fadedWhenStale(model.isStale)
                }
                work
            } else if model.problem == nil {
                QuietLine(text: "Loading performance…")
            }
        }
    }

    private var period: some View {
        PeriodControl(
            accounts: model.accounts, first: model.firstDay, last: model.lastDay, session: session)
    }

    @ViewBuilder private var days: some View {
        if let days = model.days {
            Text(days).foregroundStyle(.secondary).fixedSize()
                .accessibilityIdentifier("performance.days")
        }
    }

    // MARK: Compared with

    private var comparison: some View {
        FlowLayout(spacing: 8, lineSpacing: 6) {
            Text("Compare with").foregroundStyle(.secondary).accessibilityHidden(true)
            ForEach(model.benchmarks) { token($0) }
            if !model.offered.isEmpty {
                Menu("Add") {
                    ForEach(model.offered, id: \.symbol) { choice in
                        Button(choice.title) { model.compare(with: choice.symbol) }
                    }
                }
                .fixedSize()
                .accessibilityLabel("Add a Benchmark")
                .accessibilityIdentifier("performance.add")
            }
        }
        .controlSize(.small)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Compare with")
    }

    private func token(_ benchmark: PerformanceModel.Benchmark) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(benchmark.tone.color).frame(width: 8, height: 8)
            Text(benchmark.title)
            Button {
                model.stopComparing(with: benchmark.symbol)
            } label: {
                Image(systemName: "xmark").imageScale(.small)
            }
            .buttonStyle(.borderless)
            .help(benchmark.removal)
            .accessibilityLabel(benchmark.removal)
            .accessibilityIdentifier("performance.remove.\(benchmark.symbol)")
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Color(nsColor: .quaternarySystemFill), in: .rect(cornerRadius: 5))
        .fixedSize()
        .help(benchmark.hint ?? "")
    }

    // MARK: Figures

    private var figures: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 28) { tiles }
                VStack(alignment: .leading, spacing: 8) { tiles }
            }
            .fadedWhenStale(model.isStale)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("performance.figures")
            ForEach(model.notices, id: \.self) { notice in
                FlowLayout(spacing: 8, lineSpacing: 4) {
                    Text(notice.text).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let place = notice.place {
                        Button(place == .allocation ? "Set a Target…" : "Market Data Settings…") {
                            actions.go(place)
                        }
                        .buttonStyle(.link)
                    }
                }
                .font(.subheadline)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("performance.notice")
            }
        }
    }

    private var tiles: some View {
        ForEach(model.figures) { figure in
            ChartTiles(tiles: [figure.tile])
                .help(figure.reason ?? "")
                .accessibilityHint(figure.reason ?? "")
                .modifier(AskAboutChart(anchor: figure.anchor, ask: actions.ask))
        }
    }

    // MARK: The chart

    private var chart: some View {
        OverviewGroup(title: "Performance") {
            Picker("Chart", selection: $model.mode) {
                ForEach(PerformanceChartMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
            .fixedSize()
            .accessibilityIdentifier("performance.mode")
        } content: {
            if let chart = model.chart {
                ChartPlot(model: chart) { _ in }
                    .modifier(
                        AskAboutChart(
                            anchor: model.chartAnchor, accounts: model.accounts, ask: actions.ask)
                    )
                    .fadedWhenStale(model.isStale)
            }
        }
    }

    // MARK: Who did the work

    private var work: some View {
        OverviewGroup(title: "Who did the work") {
            Picker("Break down by", selection: $model.grouping) {
                ForEach(model.groupings, id: \.self) { Text($0.buttonTitle).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
            .fixedSize()
            .accessibilityIdentifier("performance.grouping")
        } content: {
            if let problem = model.breakdownProblem {
                ProblemLine(problem: problem, tryAgain: model.tryAgain)
            }
            AnalysisTable(
                list: breakdown, rows: model.breakdown, titles: [.versus: model.versusTitle]
            )
            .fadedWhenStale(model.breakdownIsStale)
            if let note = model.breakdownNote {
                Text(note).font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityIdentifier("performance.note")
            }
        }
    }
}

/// The page both views are: one group under another, or that there are no accounts for it.
struct AnalysisPage<Content: View>: View {
    let identifier: String
    let session: AppSession
    let isEmpty: Bool
    @ViewBuilder let content: Content

    var body: some View {
        Group {
            if isEmpty {
                NoInvestments()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) { content }
                        .frame(maxWidth: 1100, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 16)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .environment(\.values, session.values)
        .accessibilityIdentifier(identifier)
    }
}
