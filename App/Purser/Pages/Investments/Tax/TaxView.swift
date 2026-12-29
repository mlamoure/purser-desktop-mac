import PurserKit
import SwiftUI

/// The tax view: what is realized this year and what is not, one group under another.
struct TaxView: View {
    struct Actions {
        /// Opens What If I Sell for any holding.
        let sell: () -> Void
        let importLots: (_ account: String) -> Void
        let ask: (CommandID, AgentAnchor) -> Void
    }

    @Bindable var model: TaxModel
    let lists: TaxLists
    let session: AppSession
    let actions: Actions

    private var canWrite: Bool { session.person?.canWrite == true }

    var body: some View {
        if model.isEmpty { NoInvestments() } else { page }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if let problem = model.problem {
                    ProblemLine(problem: problem, tryAgain: model.tryAgain)
                }
                if model.hasNoTaxable {
                    ContentUnavailableView {
                        Label(TaxModel.noAccounts, systemImage: "building.columns")
                    } description: {
                        if let leftOut = model.leftOut { Text(leftOut) }
                    }
                    .accessibilityIdentifier("tax.empty")
                } else if model.hasRead {
                    summary.fadedWhenStale(model.isStale)
                    turning.fadedWhenStale(model.isStale)
                    unsold
                    sold
                    Text(TaxModel.noTax).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if model.problem == nil {
                    Text("Loading the tax figures…").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .frame(maxWidth: 1100, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .environment(\.values, session.values)
        .accessibilityIdentifier("tax")
    }

    // MARK: Figures

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 28) { figures }
                Grid(alignment: .topLeading, horizontalSpacing: 28, verticalSpacing: 12) {
                    let all = model.figures
                    ForEach(0..<(all.count + 1) / 2, id: \.self) { row in
                        GridRow {
                            ForEach(all[(row * 2)..<min(row * 2 + 2, all.count)], content: figure)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 8) { figures }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("tax.figures")
            if let leftOut = model.leftOut {
                QuietLine(text: leftOut).accessibilityIdentifier("tax.leftOut")
            }
        }
    }

    private var figures: some View { ForEach(model.figures, content: figure) }

    private func figure(_ figure: TaxFigure) -> some View {
        ChartTiles(tiles: [figure.tile])
            .contentShape(.rect)
            .contextMenu { asks(about: model.anchor(of: figure)) }
    }

    @ViewBuilder private func asks(about anchor: AgentAnchor) -> some View {
        Button("Ask About Selection…") { actions.ask(.askAboutSelection, anchor) }
        Button("Have Agent Change…") { actions.ask(.haveAgentChange, anchor) }
    }

    // MARK: Turning long-term soon

    @ViewBuilder private var turning: some View {
        let rows = model.turningLong
        if !rows.isEmpty {
            OverviewGroup(title: "Turning long-term soon") {
                if let all = model.showAllTurning {
                    Button(all) { model.showsEveryTurning = true }.controlSize(.small)
                }
            } content: {
                TaxTable(table: lists.turning, rows: rows, size: lists.turningSize)
            }
        }
    }

    // MARK: Not sold yet

    private var unsold: some View {
        OverviewGroup(title: "Not sold yet") {
            Button("What If I Sell…", action: actions.sell).controlSize(.small)
                .disabled(!model.canSell)
            ViewThatFits(in: .horizontal) {
                views.pickerStyle(.segmented)
                views.pickerStyle(.menu)
            }
        } content: {
            if let problem = model.unsoldProblem {
                ProblemLine(problem: problem, tryAgain: model.tryAgain)
            }
            if let empty = model.unsoldEmpty {
                QuietLine(text: empty)
            } else if model.unsoldRows.isEmpty, model.unsoldProblem == nil {
                QuietLine(text: "Loading what is not sold yet…")
            }
            TaxTable(table: lists.unsold, rows: model.unsoldRows, size: lists.unsoldSize)
                .fadedWhenStale(model.unsoldIsStale)
            if let excluded = model.excluded {
                Text(excluded).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("tax.excluded")
            }
        }
    }

    private var views: some View {
        Picker("Not sold yet", selection: $model.view) {
            ForEach(UnsoldView.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
        .accessibilityIdentifier("tax.view")
    }

    // MARK: Sold

    private var sold: some View {
        OverviewGroup(title: model.soldTitle) {
        } content: {
            ForEach(model.lotSources) { source in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(Text(source.name)): \(Text(source.words))")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if canWrite {
                        Button("Import Lots…") { actions.importLots(source.id) }
                            .controlSize(.small)
                            .accessibilityLabel("Import Lots for \(source.name)…")
                            .accessibilityIdentifier("tax.importLots")
                    }
                }
            }
            if let problem = model.soldProblem {
                ProblemLine(problem: problem, tryAgain: model.tryAgain)
            }
            if let empty = model.soldEmpty {
                QuietLine(text: empty)
            } else if model.soldRows.isEmpty, model.soldProblem == nil {
                QuietLine(text: "Loading the sales…")
            }
            TaxTable(table: lists.sold, rows: model.soldRows, size: lists.soldSize)
                .fadedWhenStale(model.soldIsStale)
        }
    }
}

/// In the toolbar: the year the tax view is of.
struct TaxYearPicker: View {
    @Bindable var model: TaxModel

    var body: some View {
        Picker("Tax Year", selection: year) {
            // As a year is written, without a separator.
            ForEach(model.years, id: \.self) { Text(verbatim: String($0)).tag(Int?.some($0)) }
        }
        .labelsHidden()
        .fixedSize()
        .help("Tax Year")
        .accessibilityIdentifier("tax.year")
    }

    /// The same choices in a menu.
    var menuItems: [NSMenuItem] {
        [.sectionHeader(title: "Tax Year")]
            + model.years.map { year in
                ActionItem(String(year), isOn: year == model.year) { model.chosenYear = year }
            }
    }

    private var year: Binding<Int?> {
        Binding {
            model.year
        } set: {
            model.chosenYear = $0
        }
    }
}
