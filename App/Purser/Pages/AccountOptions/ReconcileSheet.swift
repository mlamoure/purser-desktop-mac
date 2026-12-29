import AppKit
import PurserKit
import SwiftUI

/// Reconcile: what the bank's figure includes, until the two sides are the same.
struct ReconcileSheet: View {
    @Bindable var model: ReconcileModel
    let today: LedgerDay
    let window: NSWindow
    let say: (String) -> Void
    @State private var selection: Set<String> = []
    @State private var windowHeight: CGFloat?
    @Environment(\.values) private var values

    var body: some View {
        FormSheet(
            title: "Reconcile \(model.account.name)", action: "Done",
            isReady: { model.isCurrent && model.isSame && !$0.hasTypedProblem },
            returnKey: .savesOnceRead, save: { try await save() }
        ) {
            VStack(alignment: .leading, spacing: 14) {
                target
                list
                ReconcileFigures(model: model)
                HStack(alignment: .firstTextBaseline) {
                    if let problem = model.problem {
                        ProblemText(problem)
                        Button("Try Again") { model.tryAgain() }.controlSize(.small)
                    }
                    Spacer()
                    if let difference = model.compared?.difference, !difference.isZero {
                        // Not the default button: it posts a transaction.
                        SheetAction(
                            "Record \(model.money(difference, values)) as an Adjustment"
                        ) { try await save(difference) }
                        .disabled(!model.isCurrent)
                    }
                }
                .frame(minHeight: 24)
            }
            .labeledContentStyle(BesideStyle())
            .frame(width: 620, alignment: .leading)
        }
        .accessibilityIdentifier("account.reconcile")
        .helpTopic(.register)
        .onAppear { model.start() }
        .onReceive(
            NotificationCenter.default.publisher(
                for: NSWindow.didResizeNotification, object: window)
        ) { _ in windowHeight = window.frame.height }
        .onChange(of: model.compared) {
            if let words = model.spokenDifference(values) {
                AccessibilityNotification.Announcement(words).post()
            }
        }
    }

    // MARK: Reconcile to

    @ViewBuilder private var target: some View {
        if let online = model.online {
            Picker("Reconcile to:", selection: $model.target) {
                Text(
                    "Online balance: \(model.money(online.balance, values)) as of "
                        + model.day(online.date, values)
                ).tag(Reconcile.Target.online)
                Text("A statement").tag(Reconcile.Target.statement)
            }
            .pickerStyle(.radioGroup)
        }
        if model.target == .statement {
            HStack(alignment: .top, spacing: 24) {
                FormRow("Ending date", field: "date") {
                    DateFieldView(value: $model.endingDate, today: today)
                }
                FormRow("Ending balance", field: "balance") {
                    AmountFieldView(
                        value: $model.endingBalance, currency: model.account.currency)
                }
            }
            .fixedSize()
        }
    }

    // MARK: Not cleared

    @ViewBuilder private var list: some View {
        let items = model.list?.items ?? []
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Not cleared").font(.headline).accessibilityAddTraits(.isHeader)
                Text(model.list == nil ? "Loading…" : model.listWords(values))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("reconcile.list")
                Spacer()
                if !items.isEmpty {
                    AllToggle(allTicked: model.allTicked) { model.tick(items.map(\.id), $0) }
                }
            }
            Table(items, selection: $selection) {
                SwiftUI.TableColumn("") { (item: Reconcile.Item) in
                    TickBox(
                        label: model.spoken(item, values), isOn: model.isTicked(item)
                    ) { model.tick([item.id], $0) }
                }
                .width(20)
                SwiftUI.TableColumn("Date") { item in Text(model.day(item.date, values)) }
                    .width(min: 52, ideal: 56)
                SwiftUI.TableColumn("Payee") { item in
                    HStack(spacing: 6) {
                        Text(item.name).lineLimit(1).layoutPriority(1)
                        if let memo = item.memo {
                            Text(memo).lineLimit(1).foregroundStyle(.secondary)
                        }
                    }
                }
                .width(min: 120, ideal: 190)
                SwiftUI.TableColumn("Kind") { item in Text(item.kindName).lineLimit(1) }
                    .width(min: 80, ideal: 124)
                SwiftUI.TableColumn("Amount") { item in
                    AmountText(
                        money: item.amount, currency: model.account.currency,
                        style: AmountStyle(showsParts: true)
                    )
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 76, ideal: 88)
                .alignment(.trailing)
            }
            .onSpace { toggleSelected(items) }
            .frame(height: listHeight)
            .accessibilityLabel("Not cleared")
        }
    }

    /// What the window has room for: at its smallest the buttons would hang below its edge.
    private var listHeight: CGFloat {
        let others: CGFloat = 380
        return min(230, max(130, (windowHeight ?? window.frame.height) - others))
    }

    /// Space ticks the selected rows, or clears them when they all are.
    private func toggleSelected(_ items: [Reconcile.Item]) -> Bool {
        let chosen = items.filter { selection.contains($0.id) }
        guard !chosen.isEmpty else { return false }
        model.tick(chosen.map(\.id), !chosen.allSatisfy(model.isTicked))
        return true
    }

    private func save(_ difference: Money? = nil) async throws {
        // Taken now: another change of this window may still be ahead of it.
        let confirmed = try model.confirm(difference)
        try await UndoableWrite.irreversibly(in: window) {
            say(try await model.save(confirmed, values))
        }
    }
}

/// Purser's side, the difference and the bank's side, all three the server's.
private struct ReconcileFigures: View {
    let model: ReconcileModel
    @Environment(\.values) private var values

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            figure("Cleared in Purser, with what you ticked", model.figures?.total) {
                Text("Cleared \(model.money(model.figures?.cleared, values))")
                Text(
                    "Ticked \(model.money(model.figures?.ticked, values)) · "
                        + (model.figures?.tickedCount ?? 0).formatted())
            }
            .accessibilityIdentifier("reconcile.purser")
            VStack(alignment: .leading, spacing: 2) {
                let isSame = model.isSame
                Text(isSame ? "Same" : "Difference").foregroundStyle(.secondary)
                if isSame {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.readableGreen)
                        .font(.title3).accessibilityHidden(true)
                } else {
                    amount(model.compared?.difference)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .readAsOneText()
            .accessibilityIdentifier("reconcile.difference")
            figure(
                model.target == .online ? "Online balance" : "Statement balance",
                model.compared?.target
            ) {
                Text(
                    model.target == .online
                        ? "as of \(model.day(model.online?.date, values))"
                        : "ending \(model.day(model.endingDate, values))")
            }
            .accessibilityIdentifier("reconcile.bank")
        }
        .monospacedDigit()
        // The last figures stay while the next are on their way, and say so.
        .opacity(model.isCurrent || model.compared == nil ? 1 : 0.6)
    }

    private func amount(_ money: Money?) -> some View {
        Text(model.money(money, values)).font(.title3).fontWeight(.semibold)
            .textSelection(.enabled)
    }

    private func figure(
        _ title: String, _ money: Money?, @ViewBuilder more: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            amount(money)
            VStack(alignment: .leading, spacing: 1, content: more)
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .readAsOneText()
    }
}
