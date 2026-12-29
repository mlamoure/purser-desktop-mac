import PurserKit
import SwiftUI

/// A loan above its chart: its rate, its payment and what secures it, then the four figures.
struct LoanLines: View {
    let loan: LoanModel
    let panel: LoanPropertyPanel
    @Environment(\.values) private var values

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let payoff = loan.payoff, loan.terms != nil {
                FlowLayout(spacing: 18, lineSpacing: 4) {
                    FactsLine(facts: payoff.facts(values))
                    if let property = payoff.securedBy {
                        HStack(spacing: 4) {
                            Text("Secured by")
                            Button(property.name) {
                                panel.go(.account(property.id, transaction: nil))
                            }
                            .buttonStyle(.link)
                            .accessibilityLabel("Secured by \(property.name)")
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("loan.facts")
            } else if loan.areTermsRead, loan.terms == nil {
                VStack(alignment: .leading, spacing: 4) {
                    Text(LoanBalance.lead)
                    if AccountFacts.of(panel.session).account(panel.page.id)?.hasFeed == true {
                        Text(LoanBalance.followsLender)
                    }
                }
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let problem = loan.termsProblem {
                PanelProblem(words: problem, tryAgain: loan.tryAgain)
            }
            PanelButtons(
                panel: panel, commands: LoanPropertyCommands.loan,
                titles: loan.areTermsRead && loan.terms == nil
                    ? [.loanTerms: "Add Loan Terms…"] : [:])
            if let payoff = loan.payoff, loan.terms != nil {
                LoanFigures(tiles: payoff.figures(values))
            }
        }
    }
}

/// Figures whose explanations are longer than they are: these wrap, and the figures stay apart.
private struct LoanFigures: View {
    let tiles: [ChartTile]

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            ForEach(tiles, id: \.label) { tile in
                VStack(alignment: .leading, spacing: 1) {
                    Text(tile.label).font(.subheadline).foregroundStyle(.secondary)
                    Text(tile.value).font(.title3.weight(.semibold)).monospacedDigit()
                    if let detail = tile.detail {
                        Text(detail).font(.subheadline).foregroundStyle(.secondary)
                            .monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: 230, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// How the loan is paid off, each way beside the others, and a what-if.
struct PayoffView: View {
    @Bindable var loan: LoanModel
    let panel: LoanPropertyPanel
    @State private var width: CGFloat = 900
    @Environment(\.values) private var values

    /// From here on the what-if has room beside the chart.
    private var isWide: Bool { width >= 820 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let problem = loan.payoffProblem {
                PanelProblem(words: problem, tryAgain: loan.tryAgain)
            }
            if let payoff = loan.payoff, let chart = loan.chart {
                content(payoff, chart)
            } else if loan.payoffProblem == nil {
                ProgressView().controlSize(.small)
                    .frame(
                        maxWidth: .infinity,
                        minHeight: panel.layout.showsChart ? ChartPlot.compactHeight : nil
                    )
                    .accessibilityLabel("Loading payoff")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    }

    private func content(_ payoff: LoanPayoff, _ chart: PayoffChart) -> some View {
        let whatIf = WhatIfFields(loan: loan, isAdjustable: payoff.isAdjustable, panel: panel)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(chart.title).font(.headline).accessibilityAddTraits(.isHeader)
                Text(payoff.basis(values)).font(.subheadline).foregroundStyle(.secondary)
                    .monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    // Only the chart folds away: the comparison and the what-if are figures.
                    if panel.layout.showsChart {
                        ChartPlot(model: chart, height: ChartPlot.compactHeight) { target in
                            if case .day(let day) = target { panel.openMonth(of: day) }
                        }
                        .zIndex(1)
                        PayoffLegend(chart: chart)
                    }
                    PayoffComparison(payoff: payoff)
                }
                if isWide { whatIf.frame(width: 250) }
            }
            if !isWide { whatIf }
        }
    }
}

/// One row for the balance and one for the interest: the dashes are the same.
private struct PayoffLegend: View {
    let chart: PayoffChart

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            row("Balance", ofInterest: false)
            row("Interest", ofInterest: true)
        }
    }

    private func row(_ label: String, ofInterest: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label).font(.subheadline.weight(.medium)).frame(width: 48, alignment: .leading)
            ChartLegend(keys: chart.legend(ofInterest: ofInterest))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(label) lines")
    }
}

private struct PayoffComparison: View {
    let payoff: LoanPayoff
    @Environment(\.values) private var values

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 5) {
            GridRow {
                Text("From today")
                Text(payoff.paidHeading).gridColumnAlignment(.trailing)
                Text("Projected payoff").gridColumnAlignment(.trailing)
                Text("Interest still to pay").gridColumnAlignment(.trailing)
                Text("Against required")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
            Divider().gridCellUnsizedAxes(.horizontal)
            ForEach(payoff.rows(values)) { row in
                GridRow {
                    Text(row.label).fontWeight(.medium)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(row.paid).multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(row.payoff).fixedSize()
                    Text(row.interest).fixedSize()
                    // No amount is ever cut off: the two parts go under each other instead.
                    ViewThatFits(in: .horizontal) {
                        Text(row.against).fixedSize()
                        Text(row.against.replacing(" · ", with: "\n")).fixedSize()
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isStaticText)
                .accessibilityLabel(spoken(row))
                if let warning = row.warning {
                    note(Label(warning, systemImage: "exclamationmark.triangle"), .readableOrange)
                }
                if let balloon = row.balloon { note(Text(balloon), .secondary) }
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Payoff comparison")
        .accessibilityIdentifier("loan.comparison")
    }

    private func note(_ words: some View, _ color: Color) -> some View {
        words.font(.subheadline).foregroundStyle(color)
            .gridCellColumns(5).gridCellUnsizedAxes(.horizontal)
    }

    private func spoken(_ row: LoanPayoff.Row) -> String {
        "\(row.label). \(payoff.paidHeading) \(row.paid). Projected payoff \(row.payoff). "
            + "Interest still to pay \(row.interest). Against required \(row.against)."
    }
}

/// What a person tries. Nothing of it is saved.
private struct WhatIfFields: View {
    @Bindable var loan: LoanModel
    let isAdjustable: Bool
    let panel: LoanPropertyPanel
    @Environment(\.values) private var values

    private var summary: String? { loan.payoff?.scenarioSummary(values) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What-if, on top of your schedule").font(.headline)
                .accessibilityAddTraits(.isHeader)
            Form {
                field("Extra each payment", \.extra)
                field("One-time payment", \.onceAmount)
                LabeledContent("On") {
                    // The day starts at the household's, which comes with the first reads.
                    if let today = panel.session.today {
                        OptionalDateField(label: "On", day: $loan.whatIf.onceOn, today: today)
                    }
                }
                if isAdjustable { field("Rate from next change (%)", \.rate) }
            }
            .formStyle(.columns)
            Toggle(
                isOn: Binding {
                    loan.whatIf.canRecast && loan.whatIf.recasts
                } set: {
                    loan.whatIf.recasts = $0
                }
            ) {
                Text("Recast after it (lower the required payment, keep the end date)")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .disabled(!loan.whatIf.canRecast)
            result
            Button("Clear") { loan.whatIf = WhatIf() }.disabled(loan.whatIf.isEmpty)
                .accessibilityLabel("Clear What-If")
            HStack(spacing: 4) {
                Text("Change your payments under").foregroundStyle(.secondary)
                Button("Bills & income") { panel.go(.bills) }.buttonStyle(.link)
            }
            .font(.subheadline)
        }
        .controlSize(.small)
        .frame(maxWidth: 420, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("loan.whatIf")
        .onChange(of: loan.whatIfProblem ?? summary) {
            if let words = loan.whatIfProblem ?? summary {
                AccessibilityNotification.Announcement(words).post()
            }
        }
    }

    @ViewBuilder private var result: some View {
        if let problem = loan.whatIfProblem {
            ProblemText(problem)
        } else if loan.isUpdating {
            Text("Updating what-if…").foregroundStyle(.secondary)
        } else if let summary {
            Text(summary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .accessibilityIdentifier("loan.whatIf.result")
        }
    }

    private func field(_ label: String, _ path: WritableKeyPath<WhatIf, String>) -> some View {
        LabeledContent(label) {
            VStack(alignment: .leading, spacing: 2) {
                TextField(
                    "",
                    text: Binding {
                        loan.whatIf[keyPath: path]
                    } set: {
                        loan.whatIf[keyPath: path] = $0
                    }
                )
                .labelsHidden().frame(width: 96).monospacedDigit()
                .accessibilityLabel(label)
                if let problem = loan.whatIf.problem(in: path, values) { ProblemText(problem) }
            }
        }
    }
}
