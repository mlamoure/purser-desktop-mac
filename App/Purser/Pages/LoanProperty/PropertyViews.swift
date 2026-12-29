import PurserKit
import SwiftUI

/// A property above its chart: what it is, when it was last valued and what it cost.
struct PropertyLines: View {
    let model: PropertyModel
    let panel: LoanPropertyPanel
    @Environment(\.values) private var values

    var body: some View {
        if let property = model.property {
            VStack(alignment: .leading, spacing: 10) {
                FlowLayout(spacing: 18, lineSpacing: 4) {
                    FactsLine(facts: property.facts(values))
                    if let equity = property.equityLine(values) { FactsLine(facts: [equity]) }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("property.facts")
                if let stale = property.staleWarning(values) {
                    Label(stale, systemImage: "exclamationmark.triangle").foregroundStyle(
                        .readableOrange)
                }
                PanelButtons(panel: panel, commands: LoanPropertyCommands.property)
            }
        }
    }
}

/// How much of the property is owned: only for one that secures a loan.
struct EquityView: View {
    let model: PropertyModel
    let panel: LoanPropertyPanel
    @State private var width: CGFloat = 900
    @Environment(\.values) private var values

    private var isWide: Bool { width >= 760 }

    var body: some View {
        if model.showsEquity {
            VStack(alignment: .leading, spacing: 10) {
                Text("Equity").font(.headline).accessibilityAddTraits(.isHeader)
                if let problem = model.equityProblem {
                    PanelProblem(words: problem, tryAgain: model.tryAgain)
                }
                if let equity = model.equity {
                    figures(equity)
                    if panel.layout.showsChart { chart(equity) }
                } else if model.equityProblem == nil {
                    Text("Loading equity…").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("property.equity")
        }
    }

    private func figures(_ equity: Equity) -> some View {
        FlowLayout(spacing: 18, lineSpacing: 4) {
            if let words = equity.equityWords(values) {
                Text(words).font(.title3.weight(.semibold)).textSelection(.enabled)
            }
            if let share = equity.shareWords(values) { Text(share) }
            // The value and each loan it is less, whose name leads to it.
            FlowLayout(spacing: 4, lineSpacing: 2) {
                Text(equity.valueWords(values)).foregroundStyle(.secondary)
                ForEach(equity.loanWords(values, name: model.name), id: \.id) { loan in
                    HStack(spacing: 4) {
                        Text(loan.lead).foregroundStyle(.secondary)
                        Button(loan.name) { panel.go(.account(loan.id, transaction: nil)) }
                            .buttonStyle(.link)
                        Text(loan.owed).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .monospacedDigit()
    }

    private func chart(_ equity: Equity) -> some View {
        let beside =
            isWide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        return beside {
            VStack(alignment: .leading, spacing: 6) {
                if let chart = model.chart {
                    // A future day has no rows, and a past one is on the balance chart above.
                    ChartPlot(model: chart, height: ChartPlot.compactHeight) { _ in }.zIndex(1)
                }
                if let note = equity.futureNote(values) {
                    Text(note).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !equity.builtFrom(values).isEmpty || equity.principalThisYear != nil {
                builtFrom(equity).frame(width: 280)
            }
        }
    }

    private func builtFrom(_ equity: Equity) -> some View {
        let rows = equity.builtFrom(values)
        return VStack(alignment: .leading, spacing: 8) {
            if !rows.isEmpty {
                Text("Built from").font(.subheadline).foregroundStyle(.secondary)
                Grid(alignment: .leadingFirstTextBaseline, verticalSpacing: 5) {
                    ForEach(rows, id: \.label) { row in
                        let isTotal = row.label == rows.last?.label
                        if isTotal { Divider() }
                        GridRow {
                            Text(row.label).frame(maxWidth: .infinity, alignment: .leading)
                            Text(row.amount).monospacedDigit().gridColumnAlignment(.trailing)
                        }
                        .fontWeight(isTotal ? .semibold : .regular)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if let principal = equity.principalWords(values) {
                Text(principal).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The loans on the property, and those that could be.
struct SecuredLoansView: View {
    let model: PropertyModel
    let panel: LoanPropertyPanel
    @Environment(\.values) private var values

    var body: some View {
        if !model.linked.isEmpty || !model.free.isEmpty {
            let canChange = panel.commands.canPerform(.editPropertyDetails)
            VStack(alignment: .leading, spacing: 6) {
                Text("Loans secured by this asset").font(.headline)
                    .accessibilityAddTraits(.isHeader)
                if model.linked.isEmpty { Text("None linked.").foregroundStyle(.secondary) }
                ForEach(model.linked) { loan in
                    HStack(spacing: 10) {
                        Button(loan.name) { panel.go(.account(loan.id, transaction: nil)) }
                            .buttonStyle(.link)
                        Text(values.money(loan.balance, currency: loan.currency))
                            .monospacedDigit().foregroundStyle(.secondary)
                        if canChange {
                            Button("Unlink") { set(false, loan) }
                                .controlSize(.small)
                                .accessibilityLabel("Unlink \(loan.name)")
                        }
                    }
                }
                if canChange, !model.free.isEmpty {
                    Menu("Link a Loan") {
                        ForEach(model.free) { loan in Button(loan.name) { set(true, loan) } }
                    }
                    .fixedSize()
                    .controlSize(.small)
                    .accessibilityIdentifier("property.link")
                }
                if let problem = model.linkProblem { ProblemText(problem).announces(problem) }
            }
            .disabled(model.isLinking)
        }
    }

    private func set(_ isSecured: Bool, _ loan: SecuredLoan) {
        guard let window = panel.window else { return }
        Task {
            try? await UndoableWrite.irreversibly(in: window) {
                await model.setSecured(isSecured, loan: loan.id)
            }
        }
    }
}
