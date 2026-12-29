import PurserKit
import SwiftUI

/// How the page is laid out in its window.
@MainActor @Observable final class BudgetsLayout {
    var showsChart = true
    /// How high the chart may get: a budget with many lines scrolls its bars, so that the table
    /// keeps its room.
    private(set) var chartRoom: CGFloat = 200
    /// The toolbar of a narrow window has no room for the budget and the period, and its overflow
    /// menu cannot show them. They stand above the figures then.
    private(set) var isNarrow = false

    /// What the toolbar's other items, the period and a title that can still be read take.
    private static let toolbarWidth: CGFloat = 825

    /// Whether `isNarrow` is another one now. The budget's name counts, and the period does not: the
    /// controls would jump from month to month.
    func roomChanged(_ size: CGSize, budget: Budget?) -> Bool {
        let room = min(320, max(110, (size.height * 0.5 - 160).rounded()))
        if room != chartRoom { chartRoom = room }
        let name = budget.map(BudgetsToolbar.title) ?? ""
        let width = (name as NSString).size(
            withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]
        ).width
        guard isNarrow != (size.width < Self.toolbarWidth + width) else { return false }
        isNarrow.toggle()
        return true
    }
}

/// What stands above the lines and stays while they scroll: the figures, the chart, and from when a
/// change counts.
struct BudgetsHeader: View {
    let model: BudgetsModel
    let layout: BudgetsLayout
    let session: AppSession
    let actions: Actions

    struct Actions {
        let openCategory: (String) -> Void
        /// How high the header is at the width it has.
        let heightChanged: (CGFloat) -> Void
        /// Which budget, which period, and the budget's commands.
        let controls: () -> BudgetsToolbar
    }

    @State private var chartHeight: CGFloat = 0
    private var values: Values { session.values }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let view = model.view, let budget = model.budget {
                if layout.isNarrow { actions.controls() }
                if view.mode == .month, view.month < budget.startsOn.monthStart {
                    Text("This budget starts in \(values.month(budget.startsOn)).")
                        .foregroundStyle(.secondary)
                }
                if let status = model.status, model.isCurrent {
                    figures(status.figures(view, values))
                    ForEach(
                        status.warningWords(names: model.names, values: values), id: \.self
                    ) { words in
                        Label {
                            Text(words).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle").foregroundStyle(
                                .readableOrange)
                        }
                    }
                    if layout.showsChart, !model.lines.isEmpty { chart(budget, view) }
                } else if model.problem == nil {
                    ProgressView().controlSize(.small).accessibilityLabel("Loading")
                }
                if !budget.isArchived { applyFrom(view) }
            }
            if let problem = model.problem {
                HStack(alignment: .firstTextBaseline) {
                    FailureView(words: ErrorWords(problem))
                    Button("Try Again") { model.tryAgain() }.controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            actions.heightChanged($0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .environment(\.values, values)
    }

    private func figures(_ figures: [BudgetFigure]) -> some View {
        // Side by side with their hints broken, they leave a small window more of the table.
        let arranged =
            layout.isNarrow
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
            : AnyLayout(FlowLayout(spacing: 28, lineSpacing: 8))
        return arranged {
            ForEach(figures) { figure in
                VStack(alignment: .leading, spacing: 1) {
                    Text(figure.label).font(.subheadline).foregroundStyle(.secondary)
                    Text(values.money(figure.amount, currency: BudgetWords.currency))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(
                            figure.isNegative
                                ? AnyShapeStyle(.readableRed) : AnyShapeStyle(.primary))
                    Text(figure.hint).font(.subheadline).foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: layout.isNarrow ? .infinity : nil, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("budgets.figure.\(figure.label)")
            }
        }
    }

    @ViewBuilder private func chart(_ budget: Budget, _ view: BudgetView) -> some View {
        if let reads = session.reads {
            ScrollView {
                PurserChart(
                    .constant(.budget(id: budget.id, period: view.period)), reads: reads,
                    values: values, compact: true
                ) { target in
                    if case .category(let path) = target { actions.openCategory(path) }
                }
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    chartHeight = $0
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(max(chartHeight, 40), layout.chartRoom))
        }
    }

    private func applyFrom(_ view: BudgetView) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Picker(
                "Changes apply from",
                selection: Binding {
                    model.applyFrom
                } set: {
                    model.apply(from: $0)
                }
            ) {
                Text(view.applyLabel(values)).tag(BudgetView.ApplyFrom.period)
                Text(view.startLabel(values)).tag(BudgetView.ApplyFrom.start)
            }
            .pickerStyle(.menu)
            .fixedSize()
            .accessibilityIdentifier("budgets.applyFrom")
            Text(view.applyWords(values))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("budgets.applyFrom.words")
        }
    }
}

/// The page while there is no budget to show.
struct NoBudgetsView: View {
    let model: BudgetsModel
    let newBudget: () -> Void
    let canWrite: Bool

    var body: some View {
        VStack(spacing: 12) {
            if model.budgets == nil, let problem = model.problem {
                FailureView(words: ErrorWords(problem))
                Button("Try Again") { model.tryAgain() }
            } else {
                Text("No budgets yet").font(.title2).accessibilityAddTraits(.isHeader)
                Group {
                    Text(BudgetWords.noBudgets)
                    Text(BudgetWords.agentCanHelp)
                }
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
                HStack {
                    Button("New Budget…", action: newBudget).disabled(!canWrite)
                    if model.hasArchived {
                        Button("Show Archived Budgets") { model.showArchived(true) }
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
