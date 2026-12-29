import PurserKit
import SwiftUI

/// What waits for a decision: how much, and the first items with their buttons.
struct AttentionGroup: View {
    let model: OverviewModel
    let attention: OverviewAttention?
    let links: OverviewLinks

    var body: some View {
        OverviewGroup(title: "Needs attention") {
            ForEach(model.attention.value?.badges ?? [], id: \.self) { badge in
                Button(badge.text) { links.go(.attention) }.buttonStyle(.link)
            }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                PartView(part: model.attention, loading: "Checking attention items…") {
                    model.tryAgain(.attention)
                } content: { preview in
                    if let line = preview.clearLine { QuietLine(text: line) }
                }
                if let attention { OverviewAttentionList(attention: attention) }
            }
            if let preview = model.attention.value {
                if attention?.state.leavesOut == true {
                    Button(preview.seeAll) { links.go(.attention) }.buttonStyle(.link)
                }
                ForEach(preview.done, id: \.self) { done in
                    HStack(spacing: 8) {
                        QuietLine(text: done.text)
                        Button("See It") { links.go(.attentionItem(type: done.type, item: nil)) }
                            .buttonStyle(.link)
                            .accessibilityLabel("See It: \(done.text)")
                    }
                }
            }
        }
    }
}

/// The next bills and paychecks, and how low the checking accounts get meanwhile.
struct ComingGroup: View {
    let model: OverviewModel
    let tables: OverviewTables
    let links: OverviewLinks

    var body: some View {
        OverviewGroup(title: "Coming up") {
            Button("Bills & Income") { links.go(.bills) }.buttonStyle(.link)
        } content: {
            GroupTable(
                table: tables.coming, rows: model.coming.value ?? [],
                show: { [tables] in tables.show(coming: $0) }
            ) {
                PartView(part: model.coming, loading: "Loading expected transactions…") {
                    model.tryAgain(.coming)
                } content: { rows in
                    if rows.isEmpty {
                        QuietLine(
                            text: "Nothing expected in the next 30 days. "
                                + "Scheduled bills and paychecks show here.")
                    }
                }
            }
            if let problem = model.schedulesProblem {
                ProblemLine(problem: problem) { model.tryAgain(.coming) }
            }
            ForEach(model.forecasts) { ForecastRow(line: $0, links: links) }
        }
    }
}

/// How low an account gets, as a way to its page.
private struct ForecastRow: View {
    let line: ForecastLine
    let links: OverviewLinks

    var body: some View {
        Button {
            links.forecast(line.account)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(
                    systemName: line.isWarning
                        ? "exclamationmark.triangle" : "chart.xyaxis.line"
                )
                .foregroundStyle(
                    line.isWarning ? AnyShapeStyle(.readableOrange) : AnyShapeStyle(.secondary))
                Text(line.text).monospacedDigit().multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").imageScale(.small)
                    .foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // The button's own element: one made in its place never says that it has the keyboard.
        .accessibilityLabel(line.text)
        .accessibilityHint("Opens \(line.account.name)")
    }
}

/// The newest transactions of every account.
struct RecentGroup: View {
    let model: OverviewModel
    let tables: OverviewTables
    let links: OverviewLinks

    var body: some View {
        OverviewGroup(title: "Recent transactions") {
            Button("All Transactions") { links.go(.transactions) }.buttonStyle(.link)
        } content: {
            GroupTable(
                table: tables.recent, rows: model.recent.value ?? [],
                show: { [tables] in tables.show(recent: $0) }
            ) {
                PartView(part: model.recent, loading: "Loading recent transactions…") {
                    model.tryAgain(.recent)
                } content: { rows in
                    if rows.isEmpty {
                        QuietLine(
                            text: "No transactions yet. Connect a bank feed or import a file to "
                                + "see them here.")
                        HStack {
                            command("New Account…", .newAccount)
                            command("Import…", .importFile)
                        }
                    }
                }
            }
        }
    }

    private func command(_ title: String, _ id: CommandID) -> some View {
        Button(title) { links.perform(id) }.disabled(!links.canPerform(id))
    }
}

/// What is left of setting Purser up.
struct SetupGroup: View {
    let setup: SetupSteps
    let links: OverviewLinks
    let dismiss: () -> Void

    var body: some View {
        OverviewGroup(title: "Finish setting up") {
            Button("Dismiss", action: dismiss).controlSize(.small)
        } content: {
            ForEach(setup.steps) { step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: step.isDone ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(
                            step.isDone ? AnyShapeStyle(.readableGreen) : AnyShapeStyle(.secondary)
                        )
                        .accessibilityLabel(step.isDone ? "Done" : "To do")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(step.title)
                            .foregroundStyle(step.isDone ? .secondary : .primary)
                        if !step.isDone {
                            Text(step.detail).font(.subheadline).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 12)
                    if !step.isDone {
                        Button(step.action) { links.open(step.kind, account: setup.firstToMap) }
                            .controlSize(.small)
                    }
                }
            }
        }
    }
}

/// Bank accounts that nothing in Purser receives, each with the way to its own Map form.
struct NewAccountsGroup: View {
    let title: String
    let detail: String
    let accounts: [SetupSteps.NewAccount]
    let links: OverviewLinks

    var body: some View {
        OverviewGroup(title: title) {
            EmptyView()
        } content: {
            QuietLine(text: detail)
            ForEach(accounts) { account in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(account.name)\(bank(account))").lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 12)
                    Button("Map or Ignore…") { links.open(.map, account: account.id) }
                        .controlSize(.small)
                        .accessibilityLabel("Map or ignore \(account.name)")
                }
            }
        }
    }

    private func bank(_ account: SetupSteps.NewAccount) -> Text {
        Text(account.bank.map { " · \($0)" } ?? "").foregroundStyle(.secondary)
    }
}
