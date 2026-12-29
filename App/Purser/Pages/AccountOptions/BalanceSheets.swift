import AppKit
import PurserKit
import SwiftUI

// The sheets that post an entry: closing, a starting balance, and a brokerage's cash.

/// Closes an account, with what that posts said before it is done.
struct CloseAccountSheet: View {
    let closing: ClosingAccount
    let writer: AccountWriter
    let window: NSWindow
    @State private var category: String?
    @Environment(\.values) private var values

    var body: some View {
        FormSheet(
            title: "Close \(closing.account.name)", action: "Close Account",
            isReady: { !$0.hasTypedProblem },
            // Closing cannot be taken back with the balance it had, so Return does not do it.
            returnKey: .none, role: .destructive, save: close
        ) {
            LabeledContent("Balance now") {
                Text(closing.balanceWords(values)).monospacedDigit().textSelection(.enabled)
            }
            .readAsOneText()
            if closing.needsCategory {
                FormRow("Balancing category", field: "category") {
                    CategoryFieldView(
                        value: $category, list: closing.categories,
                        prompt: closing.makesUsualCategory ? "Adjustments (will be created)" : nil)
                }
            }
            if let consequence = closing.consequence(values) {
                Text(consequence)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("account.close.consequence")
            }
        }
        .frame(width: 460)
        .accessibilityIdentifier("account.close")
        .onAppear {
            if !closing.makesUsualCategory { category = ClosingAccount.usualCategory }
        }
    }

    private func close() async throws {
        // An empty field is the usual one, which the server makes when it is not there.
        let category = closing.needsCategory ? category ?? ClosingAccount.usualCategory : nil
        try await UndoableWrite.irreversibly(in: window) {
            try await writer.close(category: category)
        }
    }
}

struct StartingBalanceSheet: View {
    @Bindable var model: StartingBalance
    let name: String
    let window: NSWindow
    let say: (String) -> Void
    @Environment(\.values) private var values

    var body: some View {
        FormSheet(
            title: "Starting Balance of \(name)", action: "Set Starting Balance",
            isReady: { _ in model.canSave }, returnKey: .savesOnceRead, save: save
        ) {
            Text(StartingBalance.lead).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Picker("An existing starting balance", selection: $model.again) {
                Text("Stays as it is").tag(false)
                Text("Is counted anew").tag(true)
            }
            .pickerStyle(.radioGroup)
            Group {
                if let problem = model.problem {
                    ProblemText(problem)
                } else {
                    Text(model.words(values) ?? "Asking the server…")
                        .foregroundStyle(model.preview == nil ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .topLeading)
            .accessibilityIdentifier("account.starting.preview")
        }
        .frame(width: 560)
        .accessibilityIdentifier("account.starting")
        .onAppear { model.ask() }
        .onChange(of: model.preview) {
            if let words = model.words(values) {
                AccessibilityNotification.Announcement(words).post()
            }
        }
    }

    private func save() async throws {
        try await UndoableWrite.irreversibly(in: window) { say(try await model.save(values)) }
    }
}

/// Reconciles what a brokerage account holds in cash.
struct CashReconcileSheet: View {
    let account: AccountSettings
    let today: LedgerDay
    let names: PathNames
    let window: NSWindow
    let say: (String) -> Void

    @State private var model: CashReconcileModel
    @Environment(\.values) private var values

    init(
        account: AccountSettings, today: LedgerDay, writer: AccountWriter, names: PathNames,
        window: NSWindow, say: @escaping (String) -> Void
    ) {
        self.account = account
        self.today = today
        self.names = names
        self.window = window
        self.say = say
        _model = State(initialValue: CashReconcileModel(day: today, writer: writer))
    }

    private var preview: String? {
        model.preview?.preview(values, currency: account.currency, names: names)
    }

    var body: some View {
        FormSheet(
            title: "Reconcile the Cash of \(account.name)", action: "Reconcile",
            isReady: { !$0.hasTypedProblem && model.preview != nil },
            returnKey: .savesOnceRead, save: save
        ) {
            FormRow("Statement date", field: "date") {
                DateFieldView(value: $model.cash.day, today: today)
            }
            FormRow("Statement balance", field: "balance") {
                AmountFieldView(value: $model.cash.balance, currency: account.currency)
            }
            Picker("The statement includes", selection: $model.cash.includesPending) {
                Text("Posted only").tag(false)
                Text("Posted and pending").tag(true)
            }
            .accessibilityLabel("The statement includes")
            FormRow("Note (optional)", field: "note") {
                TextField("", text: $model.cash.note.limited(to: CashReconcile.longestNote))
                    .accessibilityLabel("Note (optional)")
            }
            Group {
                if let problem = model.problem {
                    ProblemText(problem)
                } else if let preview {
                    Text(preview).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .topLeading)
            .accessibilityIdentifier("account.cash.preview")
        }
        .frame(width: 460)
        .accessibilityIdentifier("account.cash")
        .onChange(of: preview) {
            if let preview { AccessibilityNotification.Announcement(preview).post() }
        }
    }

    private func save() async throws {
        let confirmed = try model.confirm()
        try await UndoableWrite.irreversibly(in: window) {
            say(try await model.save(confirmed).result(values, currency: account.currency))
        }
    }
}
