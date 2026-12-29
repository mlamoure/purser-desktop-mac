import PurserKit
import SwiftUI

/// Everything above the table: the value over time, the figures, and what the table shows.
struct HoldingsHeader: View {
    struct Actions {
        let columnSets: ColumnSetActions
        let ask: (CommandID) -> Void
        let openPrices: () -> Void
        let importLots: (() -> Void)?
        let heightChanged: (CGFloat) -> Void
    }

    let model: HoldingsModel
    @Bindable var choices: InvestmentChoices
    let session: AppSession
    let shown: ShownColumns
    let actions: Actions

    private var isAccount: Bool { model.account != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // What a reconcile did, as the register says it: this view may be the one in front.
            if let result = model.account.flatMap({ AccountFacts.of(session).result(of: $0) }) {
                Text(result).textSelection(.enabled).accessibilityIdentifier("account.result")
            }
            if let problem = model.problem, model.hasRead {
                ProblemLine(problem: problem, tryAgain: model.tryAgain)
            }
            if !isAccount { value }
            if !model.tiles.isEmpty {
                figures.fadedWhenStale(model.isStale)
            } else if model.problem == nil {
                Text("Loading holdings…").foregroundStyle(.secondary)
            } else if let problem = model.problem, !model.hasRead {
                ProblemLine(problem: problem, tryAgain: model.tryAgain)
            }
            controls
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            actions.heightChanged($0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .environment(\.values, session.values)
    }

    // MARK: The value

    @ViewBuilder private var value: some View {
        if let problem = model.chartProblem {
            ProblemLine(problem: problem, tryAgain: model.tryAgain)
        }
        if let chart = model.chart {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 16) {
                    if let total = chart.tiles.first { ValueFigure(tile: total) }
                    Spacer(minLength: 0)
                    PeriodPicker(choices: choices, values: session.values)
                }
                ChartPlot(model: chart, height: Self.chartHeight) { _ in }
                    .padding(.horizontal, -6)
                    .contextMenu {
                        Button("Ask About Selection…") { actions.ask(.askAboutSelection) }
                        Button("Have Agent Change…") { actions.ask(.haveAgentChange) }
                    }
                    .fadedWhenStale(model.chartIsStale)
            }
        }
    }

    /// Low enough that the smallest window shows some rows under it.
    private static let chartHeight = 120.0

    // MARK: Figures

    private var figures: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if isAccount {
                    ChartTiles(tiles: model.tiles)
                } else {
                    ChartFigures(tiles: model.tiles)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("holdings.figures")
            if let notice = model.priceNotice {
                // Where prices come from is said by the button: it opens that place.
                FlowLayout(spacing: 8, lineSpacing: 4) {
                    Label(notice, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Market Data Settings…", action: actions.openPrices)
                        .buttonStyle(.link)
                }
                .font(.subheadline)
                .accessibilityIdentifier("holdings.prices")
            }
        }
    }

    // MARK: What the table shows

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { choicesOfRows(isWide: true) }
            HStack(spacing: 12) { choicesOfRows(isWide: false) }
        }
        .controlSize(.small)
    }

    @ViewBuilder private func choicesOfRows(isWide: Bool) -> some View {
        if !isAccount {
            HStack(spacing: 6) {
                Text("Group by").foregroundStyle(.secondary).accessibilityHidden(true)
                grouping(isWide: isWide)
            }
            .fixedSize()
        }
        HStack(spacing: 6) {
            Text("Columns").foregroundStyle(.secondary).accessibilityHidden(true)
            ColumnSetPopUp(
                columns: shown.ordered, sets: .of(session.preferences), actions: actions.columnSets)
        }
        .fixedSize()
        if isAccount, model.showsPeriod {
            PeriodPicker(choices: choices, values: session.values)
        }
        Spacer(minLength: 0)
        if let today = session.today, let day = model.day {
            HStack(spacing: 6) {
                Text("As of").foregroundStyle(.secondary).accessibilityHidden(true)
                DateFieldView(
                    value: Binding {
                        day
                    } set: {
                        // A day out of bounds is not asked for: the field says why.
                        if $0 <= today { choices.choose($0, today: today) }
                    }, today: today, latest: today
                )
                .environment(\.formField, FormFieldName(id: "asOf", label: "As of"))
                .accessibilityIdentifier("holdings.asOf")
                if choices.asOf != nil {
                    Button("Today") { choices.asOf = nil }
                }
            }
            .fixedSize()
        }
        if let importLots = actions.importLots, session.person?.canWrite == true {
            Button("Import Lots…", action: importLots)
        }
    }

    @ViewBuilder private func grouping(isWide: Bool) -> some View {
        let picker = Picker("Group by", selection: $choices.grouping) {
            ForEach(HoldingsGrouping.allCases, id: \.self) { Text($0.buttonTitle).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
        .accessibilityIdentifier("holdings.grouping")
        if isWide { picker.pickerStyle(.segmented) } else { picker.pickerStyle(.menu) }
    }
}

extension HoldingsGrouping {
    /// As the segment of a control has it.
    var buttonTitle: String {
        switch self {
        case .account: "Account"
        case .holding: "Holding"
        case .taxType: "Tax Type"
        case .assetClass: "Asset Class"
        }
    }
}

/// The value now, and what it gained in the period.
private struct ValueFigure: View {
    let tile: ChartTile

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(tile.label).font(.subheadline).foregroundStyle(.secondary)
            Text(tile.value).font(.title2.weight(.semibold)).textSelection(.enabled)
            if let detail = tile.detail {
                Text(detail).font(.subheadline).foregroundStyle(tile.detailTone.wordColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .monospacedDigit()
        .readAsOneText()
        .accessibilityIdentifier("holdings.value")
    }
}

/// 1M to All, as small segments, or as a menu where they do not fit.
struct PeriodPicker: View {
    @Bindable var choices: InvestmentChoices
    let values: Values

    var body: some View {
        Picker("Period", selection: $choices.period) {
            ForEach(InvestmentPeriod.allCases, id: \.self) { Text($0.label(values)).tag($0) }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .controlSize(.small)
        .fixedSize()
        .accessibilityIdentifier("investments.period")
    }
}

/// In the place of everything, until there is a brokerage account.
struct NoInvestments: View {
    var body: some View {
        ContentUnavailableView {
            Label("No brokerage accounts yet.", systemImage: "chart.line.uptrend.xyaxis")
        } actions: {
            Button("New Account…") {
                CommandCenter.shared.perform(.newAccount, from: NSApp.mainWindow)
            }
        }
    }
}

extension View {
    /// Figures of an earlier choice, once their successors are a moment late.
    func fadedWhenStale(_ isStale: Bool) -> some View {
        opacity(isStale ? 0.45 : 1)
            .animation(isStale ? .easeIn(duration: 0.15).delay(0.25) : nil, value: isStale)
    }
}
