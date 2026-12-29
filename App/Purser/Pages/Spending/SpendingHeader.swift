import PurserKit
import SwiftUI

/// Everything above the table: what is applied, the figures, and the months.
struct SpendingHeader: View {
    struct Actions {
        let openMonth: (LedgerDay) -> Void
        let ask: (CommandID) -> Void
        let clear: () -> Void
        let heightChanged: (CGFloat) -> Void
    }

    @Bindable var model: SpendingPageModel
    let session: AppSession
    let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let problem = model.problem {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("spending.problem")
                    Button("Try Again") { model.tryAgain() }.controlSize(.small)
                }
            }
            if let today = session.today, let dates = model.customDates {
                CustomDates(model: model, dates: dates, today: today)
            }
            tokens
            if model.tiles.isEmpty {
                if model.problem == nil {
                    Text("Loading spending…").foregroundStyle(.secondary)
                }
            } else {
                figures.dimmed(model.figuresAreStale)
            }
            if let chart = model.chart { months(chart) }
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

    @ViewBuilder private var tokens: some View {
        let options = model.filterOptions
        if !model.pageFilter.tokens(options).isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                FilterTokens(filter: $model.pageFilter, options: options)
                Button("Clear All", action: actions.clear).buttonStyle(.link).fixedSize()
            }
        }
    }

    private var figures: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 16) {
                ForEach(model.tiles, id: \.label) { FigureColumn(tile: $0) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("spending.figures")
            if let adjustments = model.adjustments {
                Text(adjustments).font(.subheadline).foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private func months(_ chart: any ChartModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Month by month").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Picker("Category shown in the chart", selection: $model.query.category) {
                    Text("All spending").tag(String?.none)
                    Divider()
                    ForEach(model.chartCategories) { Text($0.name).tag(String?.some($0.id)) }
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .accessibilityIdentifier("spending.chartCategory")
            }
            ChartPlot(model: chart, height: Self.chartHeight) { target in
                if case .day(let month) = target { actions.openMonth(month) }
            }
            .padding(.horizontal, -6)
            .contextMenu {
                Button("Ask About Selection…") { actions.ask(.askAboutSelection) }
                Button("Have Agent Change…") { actions.ask(.haveAgentChange) }
            }
            .dimmed(model.chartIsStale)
        }
    }

    /// Low enough that the smallest window shows some rows under it.
    private static let chartHeight = 140.0
}

extension View {
    /// Figures of an earlier choice, once their successors are a moment late.
    fileprivate func dimmed(_ isStale: Bool) -> some View {
        opacity(isStale ? 0.45 : 1)
            .animation(isStale ? .easeIn(duration: 0.15).delay(0.25) : nil, value: isStale)
    }
}

/// One of the three figures. They stay side by side in any window: what is long breaks.
private struct FigureColumn: View {
    let tile: ChartTile

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(tile.label).font(.subheadline).foregroundStyle(.secondary)
            Text(tile.value).font(.title3.weight(.semibold)).foregroundStyle(tile.tone.wordColor)
                .textSelection(.enabled)
            if let detail = tile.detail {
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .monospacedDigit()
        .frame(maxWidth: 280, alignment: .leading)
        .readAsOneText()
    }
}

/// The two days of custom dates, and why they are not read.
private struct CustomDates: View {
    let model: SpendingPageModel
    let dates: (start: LedgerDay, end: LedgerDay)
    let today: LedgerDay

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("From").accessibilityHidden(true)
            field("From", dates.start) { model.setCustomDates(from: $0, to: dates.end) }
            Text("To").accessibilityHidden(true).padding(.leading, 8)
            field("To", dates.end) { model.setCustomDates(from: dates.start, to: $0) }
            if let problem = model.datesProblem { ProblemText(problem).padding(.leading, 8) }
        }
    }

    private func field(
        _ label: String, _ day: LedgerDay, set: @escaping (LedgerDay) -> Void
    ) -> some View {
        DateFieldView(value: Binding(get: { day }, set: set), today: today)
            .environment(\.formField, FormFieldName(id: label, label: label))
            .fixedSize()
    }
}

/// In the toolbar: the period, and the accounts that count.
struct SpendingToolbar: View {
    @Bindable var model: SpendingPageModel
    let session: AppSession

    var body: some View {
        HStack(spacing: 6) {
            Picker("Period", selection: period) {
                ForEach(SpendingPeriod.presets, id: \.self) { Text($0.label).tag($0.label) }
                Divider()
                Text(Self.custom).tag(Self.custom)
            }
            .labelsHidden()
            .fixedSize()
            .help("Period")
            .accessibilityIdentifier("spending.period")
            FilterButton(filter: $model.pageFilter, options: model.filterOptions)
        }
        .environment(\.values, session.values)
    }

    /// The same choices in a menu. The accounts are many, and have a panel.
    var menuItems: [NSMenuItem] {
        let period = period
        func item(_ label: String) -> NSMenuItem {
            ActionItem(label, isOn: label == period.wrappedValue) { period.wrappedValue = label }
        }
        return SpendingPeriod.presets.map { item($0.label) }
            + [
                .separator(), item(Self.custom), .separator(),
                CommandCenter.menuItem(.showFilter),
            ]
    }

    private static let custom = "Custom Dates"

    private var period: Binding<String> {
        Binding {
            model.query.period.label
        } set: { label in
            if let preset = SpendingPeriod.presets.first(where: { $0.label == label }) {
                model.choose(preset)
            } else {
                model.chooseCustomDates()
            }
        }
    }
}

/// The page's filter, as the kit's Filter button and tokens take it.
extension SpendingPageModel {
    var filterOptions: FilterOptions { FilterOptions(accounts: accounts) }

    var pageFilter: PageFilter {
        get {
            var filter = PageFilter()
            filter.accounts = query.accounts
            return filter
        }
        set { query.accounts = newValue.accounts }
    }
}

/// In the place of everything, until something was spent on a category.
struct NoSpending: View {
    let openTransactions: () -> Void
    let openRules: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("No categorized spending yet", systemImage: "chart.bar")
        } description: {
            Text(
                "This page adds up transactions by category. Once spending has categories, it shows where the money went, month by month."
            )
        } actions: {
            Button("Open Transactions", action: openTransactions)
            Button("Set Up Rules…", action: openRules).buttonStyle(.link)
        }
    }
}
