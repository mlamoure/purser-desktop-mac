import PurserKit
import SwiftUI

/// What stands above the register and stays while it scrolls: the balances, the chart, the filters
/// that are on, and what the Not Cleared view explains.
struct AccountHeader: View {
    @Bindable var model: AccountPageModel
    let layout: AccountPageLayout
    let session: AppSession
    let notes: EditNotes?
    let actions: Actions

    struct Actions {
        let openDay: (LedgerDay) -> Void
        let showEstimates: () -> Void
        let keep: (OlderSplitEntries.Entry) -> Void
        let go: (Route) -> Void
        /// A loan's or a property's own figures.
        let panel: AccountPanel?
        /// How high the header is at the width it has.
        let heightChanged: (CGFloat) -> Void
    }

    var body: some View {
        Group {
            // Their figures are more than a small window has room for, so these scroll and leave
            // the register its rows.
            if AccountPageLayout.isLong(model.account?.type) {
                ScrollView { content }.scrollBounceBehavior(.basedOnSize)
            } else {
                content
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .environment(\.values, session.values)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let account = model.account {
                AccountBalances(
                    account: account,
                    summary: BalanceSummary(account, values: session.values, today: session.today),
                    change: model.accountChange?.balance,
                    showNotCleared: model.showNotCleared)
                let panel = AccountPageLayout.isLong(account.type) ? actions.panel : nil
                panel?.lines
                if layout.showsChart, !layout.hasOwnChart { chart(account) }
                panel?.figures
            }
            if let result = AccountFacts.of(session).result(of: model.id) {
                Text(result).textSelection(.enabled).accessibilityIdentifier("account.result")
            }
            if let notes { EditNoticeLine(notes: notes) }
            if let problem = model.problem, model.account != nil { FailureView(words: problem) }
            link
            FilterTokens(
                filter: $model.pageFilter, options: model.filterOptions(today: session.today))
            if model.filters.view == .notCleared { notCleared }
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
    }

    @ViewBuilder private func chart(_ account: RegisterAccount) -> some View {
        if let request = Binding($model.chart), let reads = session.reads {
            let hasForecast = request.wrappedValue.forecast != nil
            ZStack(alignment: .topTrailing) {
                chartView(request, reads, account, hasForecast)
                if hasForecast {
                    Button(action: actions.showEstimates) {
                        Label("Show Estimate Details", systemImage: "info.circle")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .help("Upcoming and estimate details")
                    .accessibilityIdentifier("account.estimates")
                }
            }
        }
    }

    private func chartView(
        _ request: Binding<ChartRequest>, _ reads: Reads, _ account: RegisterAccount,
        _ hasForecast: Bool
    ) -> some View {
        var chart = PurserChart(
            request, reads: reads, values: session.values, compact: true,
            offersForecast: !account.isClosed
        ) { target in
            if case .day(let day) = target { actions.openDay(day) }
        }
        if hasForecast { chart.command = ("Show Estimate Details", actions.showEstimates) }
        // Its last button keeps clear of the Info button.
        return chart.padding(.trailing, hasForecast ? 28 : 0)
    }

    @ViewBuilder private var link: some View {
        switch model.link {
        case .moved(let account, let transaction):
            Button("Open Transaction in Its Current Account") {
                actions.go(.account(account, transaction: transaction))
            }
            .buttonStyle(.link)
        case .failed(let sentence): ProblemText(sentence)
        case nil: EmptyView()
        }
    }

    @ViewBuilder private var notCleared: some View {
        if let account = model.account {
            let total = account.notClearedTotal(
                isNarrowed: model.filters.isNarrowed, values: session.values)
            if total != nil || account.notClearedNote != nil {
                VStack(alignment: .leading, spacing: 2) {
                    if let total {
                        Text("\(total.words) · \(total.total)").monospacedDigit()
                            .accessibilityIdentifier("account.notCleared.total")
                    }
                    if let note = account.notClearedNote {
                        Text(note).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            if let kept = model.kept { Text(kept).foregroundStyle(.secondary) }
            if !model.olderEntries.isEmpty {
                OlderEntriesView(
                    entries: model.olderEntries, currency: account.currency, keep: actions.keep)
            }
        }
    }
}

/// How the page is laid out in its window.
@MainActor @Observable final class AccountPageLayout {
    var showsChart = true
    /// A loan with terms shows its payoff in place of the balance chart.
    var hasOwnChart = false

    /// Whether the header of such an account can be longer than the window.
    static func isLong(_ type: String?) -> Bool { type == "loan" || type == "property" }
}

/// Older split entries that no bank transaction fits, each with Keep.
private struct OlderEntriesView: View {
    let entries: [OlderSplitEntries.Entry]
    let currency: String
    let keep: (OlderSplitEntries.Entry) -> Void
    @Environment(\.values) private var values

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(OlderSplitEntries.title).font(.headline)
            Text(OlderSplitEntries.note).font(.subheadline).foregroundStyle(.secondary)
            // A long list scrolls by itself and leaves the register its room.
            ScrollView {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14) {
                    ForEach(entries) { entry in
                        GridRow {
                            Text(entry.date.map { values.day($0) } ?? "").foregroundStyle(
                                .secondary)
                            Text(entry.name).lineLimit(1)
                            AmountText(money: entry.amount, currency: currency)
                                .gridColumnAlignment(.trailing)
                            Button("Keep") { keep(entry) }.controlSize(.small)
                                .accessibilityLabel("Keep \(entry.name)")
                        }
                    }
                }
            }
            .frame(maxHeight: min(CGFloat(entries.count) * 26, 130))
        }
    }
}
