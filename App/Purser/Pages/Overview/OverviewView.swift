import PurserKit
import SwiftUI

/// The page: quiet groups on the window's background.
struct OverviewView: View {
    let session: AppSession
    let reads: Reads
    let model: OverviewModel
    let tables: OverviewTables
    let attention: OverviewAttention?
    let scroll: PageScroll
    let links: OverviewLinks

    @AppStorage("overview.setupDismissed") private var isSetupDismissed = false

    var body: some View {
        ScrollView {
            OverviewLayout {
                if !isSetupDismissed, !model.setup.isFinished {
                    SetupGroup(setup: model.setup, links: links) { isSetupDismissed = true }
                        .column(.both)
                }
                // Also while a step is open: the bank's new accounts are none of the steps.
                if let words = model.setup.newAccountsWords {
                    NewAccountsGroup(
                        title: words.title, detail: words.detail,
                        accounts: model.setup.newAccounts, links: links
                    )
                    .column(.both)
                }
                NetWorthGroup(model: model, reads: reads).column(.leading)
                AttentionGroup(model: model, attention: attention, links: links)
                    .column(.trailing)
                SpendingGroup(model: model, reads: reads, today: session.today, links: links)
                    .column(.leading)
                ComingGroup(model: model, tables: tables, links: links).column(.trailing)
                RecentGroup(model: model, tables: tables, links: links).column(.both)
            }
            .frame(maxWidth: 1280)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .remembers(scroll, hasRead: hasRead)
        .environment(\.values, session.values)
        .accessibilityIdentifier("overview")
    }

    private var hasRead: Bool { !model.recent.isLoading && !model.coming.isLoading }
}

/// A group: its name, a quiet link or a choice beside it, and what it shows.
struct OverviewGroup<Trailing: View, Content: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(title).font(.headline).fixedSize().accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    HStack(alignment: .firstTextBaseline, spacing: 12) { trailing }
                }
                Divider()
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Tab goes through one group before the next. Without it macOS 26 goes by height across both
        // columns, and from the last list in view back to the top.
        .focusSection()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// A read that failed, with the way to ask again. The other groups stay as they are.
struct ProblemLine: View {
    let problem: String
    let tryAgain: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            Button("Try Again", action: tryAgain).controlSize(.small)
        }
    }
}

/// A line for a group with nothing in it, or not read yet.
struct QuietLine: View {
    let text: String

    var body: some View {
        Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// What a group shows of a read: its problem, its content, or that it is on its way.
struct PartView<Value: Sendable & Equatable, Content: View>: View {
    let part: OverviewModel.Part<Value>
    let loading: String
    let tryAgain: () -> Void
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        if let problem = part.problem { ProblemLine(problem: problem, tryAgain: tryAgain) }
        if let value = part.value {
            content(value)
        } else if part.isLoading {
            QuietLine(text: loading)
        }
    }
}
