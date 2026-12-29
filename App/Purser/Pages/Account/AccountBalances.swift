import PurserKit
import SwiftUI

/// The balances in one line: Purser's, the bank's, and whether they agree.
struct AccountBalances: View {
    let account: RegisterAccount
    let summary: BalanceSummary
    /// What the balance was before a change of a moment ago, and the agent that made it.
    let change: String?
    let showNotCleared: () -> Void
    @Environment(\.values) private var values

    var body: some View {
        FlowLayout(spacing: 28, lineSpacing: 8) {
            BalanceFigure(
                label: summary.label, change: change, value: summary.balance,
                detail: summary.detail, title: "Purser balance, today", lines: summary.lines,
                note: BalanceSummary.note)
            if let online = summary.online {
                BalanceFigure(
                    label: "Online balance", value: online.balance ?? "—", detail: online.asOf,
                    title: "Online balance", lines: online.lines,
                    // "Not compared" says why it stands apart.
                    isQuiet: online.isStale)
            }
            if summary.verdict != nil || summary.credit != nil || summary.unavailable != nil
                || !account.settings(values: values).isEmpty
            {
                VStack(alignment: .leading, spacing: 3) {
                    verdict
                    if let unavailable = summary.unavailable {
                        Text(unavailable).foregroundStyle(.secondary)
                    }
                    if let credit = summary.credit {
                        Text(credit)
                            .monospacedDigit()
                            .foregroundStyle(
                                summary.isOverLimit
                                    ? AnyShapeStyle(.readableRed) : AnyShapeStyle(.primary))
                    }
                    ForEach(account.settings(values: values), id: \.self) { fact in
                        Text(fact).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline)
            }
        }
    }

    @ViewBuilder private var verdict: some View {
        switch summary.verdict {
        case .notCleared(let words):
            Button(words, action: showNotCleared)
                .buttonStyle(.link)
                .monospacedDigit()
                .help("Transactions still to clear on this account")
                .accessibilityIdentifier("account.notCleared")
        case .difference(let words):
            Text(words).monospacedDigit().foregroundStyle(.readableOrange)
        case .same:
            Label("Same", systemImage: "checkmark").foregroundStyle(.secondary)
        case .notCompared:
            Text("not compared").foregroundStyle(.secondary)
        case nil: EmptyView()
        }
        if let difference = summary.difference {
            Text(difference).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}

/// A balance that opens what it is made of, by a click or Space.
private struct BalanceFigure: View {
    let label: String
    var change: String?
    let value: String
    let detail: String?
    let title: String
    let lines: [BalanceSummary.Line]
    var note: String?
    var isQuiet = false
    @State private var isOpen = false

    var body: some View {
        if lines.isEmpty {
            figure.accessibilityElement(children: .combine)
        } else {
            Button {
                isOpen.toggle()
            } label: {
                figure.contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows what it is made of")
            .popover(isPresented: $isOpen, arrowEdge: .bottom) { breakdown }
        }
    }

    private var figure: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(label)
                // On the label's line: the page keeps its height, and the rows their place.
                if let change { Text("· \(change)").foregroundStyle(.primary) }
                if !lines.isEmpty {
                    Image(systemName: "chevron.down").imageScale(.small).accessibilityHidden(true)
                }
            }
            .font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
                .foregroundStyle(isQuiet ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
        }
        .fixedSize()
        .background {
            if change != nil {
                RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.25))
                    .padding(.horizontal, -6).padding(.vertical, -3)
            }
        }
    }

    private var breakdown: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 4) {
                ForEach(lines, id: \.self) { line in
                    GridRow {
                        Text(line.label).foregroundStyle(.secondary)
                        Text(line.value).monospacedDigit().gridColumnAlignment(.trailing)
                    }
                }
            }
            if let note {
                Text(note).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: 340, alignment: .leading)
        .textSelection(.enabled)
    }
}
