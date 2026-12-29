import PurserKit
import SwiftUI

/// What investments are made of: the mix beside its target, what is unclassified, where each class
/// sits, and the mix over time.
struct AllocationView: View {
    struct Actions {
        let ask: (CommandID, AgentAnchor) -> Void
        let perform: (CommandID) -> Void
        let classify: (ClassifiedHolding) -> Void
        let showUnclassified: () -> Void
        let haveAgentClassify: () -> Void
    }

    @Bindable var model: AllocationModel
    let mix: AnalysisList<MixColumn>
    let location: AnalysisList<LocationColumn>
    let session: AppSession
    let actions: Actions

    var body: some View {
        AnalysisPage(identifier: "allocation", session: session, isEmpty: model.accounts.isEmpty) {
            assets
            if model.hasRead, !model.isEmpty {
                if let found = model.unclassified { unclassified(found) }
                if model.showsLocation { places }
            }
            history
        }
    }

    // MARK: The mix

    private var assets: some View {
        OverviewGroup(title: "Your asset mix") {
            day
            if model.canSetTarget {
                Button(model.hasTarget ? "Edit Target…" : "Set Target…") {
                    actions.perform(.setTarget)
                }
                .controlSize(.small)
                .accessibilityIdentifier("allocation.target")
            }
        } content: {
            if let problem = model.problem {
                ProblemLine(problem: problem, tryAgain: model.tryAgain)
            }
            if model.isEmpty {
                QuietLine(text: "Nothing is held on this day.")
            } else if !model.hasRead {
                if model.problem == nil { QuietLine(text: "Loading the asset mix…") }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    MixBar(slices: model.bar, label: "Asset mix", height: 18)
                        .modifier(AskAboutChart(anchor: model.mixAnchor, ask: actions.ask))
                    if let words = model.targetWords {
                        VStack(alignment: .leading, spacing: 4) {
                            MixBar(slices: model.targetBar, label: "Target", height: 8)
                            Text(
                                [words, model.targetNote].compactMap(\.self).joined(separator: ". ")
                            )
                            .font(.subheadline).foregroundStyle(.secondary)
                            .accessibilityIdentifier("allocation.targetWords")
                        }
                    }
                    AnalysisTable(
                        list: mix, rows: model.rows,
                        columns: MixColumn.allCases.filter { !$0.needsTarget || model.hasTarget })
                }
                .fadedWhenStale(model.isStale)
            }
        }
    }

    @ViewBuilder private var day: some View {
        if let today = session.today, let day = model.day {
            HStack(spacing: 6) {
                Text("As of").foregroundStyle(.secondary).accessibilityHidden(true)
                DateFieldView(
                    value: Binding {
                        day
                    } set: {
                        // A day out of bounds is not asked for: the field says why.
                        if $0 <= today { model.choices.choose($0, today: today) }
                    }, today: today, latest: today
                )
                .environment(\.formField, FormFieldName(id: "asOf", label: "As of"))
                .accessibilityIdentifier("allocation.asOf")
                if model.choices.asOf != nil {
                    Button("Today") { model.choices.asOf = nil }
                }
            }
            .controlSize(.small)
            .fixedSize()
        }
    }

    // MARK: Unclassified

    private func unclassified(_ found: AllocationModel.Unclassified) -> some View {
        OverviewGroup(title: "Unclassified") {
        } content: {
            QuietLine(text: found.title)
            FlowLayout(spacing: 8, lineSpacing: 6) {
                if model.canClassify {
                    ForEach(found.holdings, id: \.self) { holding in
                        Button("Classify \(holding.symbol)…") { actions.classify(holding) }
                            .help(holding.name ?? "")
                            .accessibilityIdentifier("allocation.classify.\(holding.symbol)")
                    }
                }
                if found.more > 0 {
                    Button("\(found.more) More", action: actions.showUnclassified)
                        .buttonStyle(.link)
                }
                if session.agent.canAsk {
                    Button(
                        "Have \(session.agent.name) Classify Them…",
                        action: actions.haveAgentClassify
                    )
                    .accessibilityIdentifier("allocation.agent")
                }
            }
            .controlSize(.small)
        }
        .fadedWhenStale(model.isStale)
    }

    // MARK: Where each class sits

    private var places: some View {
        OverviewGroup(title: "Where each class sits") {
            Picker("Where each class sits", selection: $model.location) {
                Text("By Tax Type").tag(LocationGrouping.taxType)
                Text("By Account Group").tag(LocationGrouping.group)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
            .fixedSize()
            .accessibilityIdentifier("allocation.location")
        } content: {
            AnalysisTable(
                list: location, rows: model.locationRows(model.location),
                columns: model.locationColumns(model.location)
            )
            .modifier(AskAboutChart(anchor: model.locationAnchor, ask: actions.ask))
            .fadedWhenStale(model.isStale)
        }
    }

    // MARK: Mix over time

    private var history: some View {
        OverviewGroup(title: "Mix over time") {
        } content: {
            PeriodControl(
                accounts: model.accounts, first: model.firstDay, last: model.lastDay,
                session: session)
            if let problem = model.chartProblem {
                ProblemLine(problem: problem, tryAgain: model.tryAgain)
            }
            if let chart = model.chart {
                ChartPlot(model: chart) { _ in }
                    .modifier(
                        AskAboutChart(
                            anchor: model.chartAnchor, accounts: model.accounts, ask: actions.ask)
                    )
                    .fadedWhenStale(model.chartIsStale)
            } else if model.chartProblem == nil {
                QuietLine(text: "Loading the mix over time…")
            }
        }
    }
}

/// A whole that is divided among the classes.
private struct MixBar: View {
    let slices: [MixSlice]
    let label: String
    let height: CGFloat

    var body: some View {
        Canvas { context, size in
            context.clip(
                to: Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4))
            var x = 0.0
            for slice in slices {
                let width = slice.width * size.width
                context.fill(
                    Path(CGRect(x: x, y: 0, width: width, height: size.height)),
                    with: .color(ChartTone.assetClass(slice.assetClass).color))
                x += width
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel("\(label): \(slices.map(\.words).joined(separator: ", "))")
        .accessibilityIdentifier("allocation.bar.\(label)")
    }
}
