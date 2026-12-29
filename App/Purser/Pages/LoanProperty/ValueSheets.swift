import AppKit
import PurserKit
import SwiftUI

// What a property is worth or what is owed on a loan, as somebody states it: the whole of it, or by
// how much it changed.

/// The balance your lender states, or the value of a property.
struct ValueRecordSheet: View {
    let account: AccountSettings
    let today: LedgerDay
    let writer: LoanPropertyWriter
    let window: NSWindow
    let say: (String) -> Void

    @State private var record: ValueRecord
    @Environment(\.values) private var values

    init(
        account: AccountSettings, today: LedgerDay, writer: LoanPropertyWriter, window: NSWindow,
        say: @escaping (String) -> Void
    ) {
        self.account = account
        self.today = today
        self.writer = writer
        self.window = window
        self.say = say
        _record = State(initialValue: ValueRecord(today: today))
    }

    private var isLoan: Bool { account.type == "loan" }

    var body: some View {
        FormSheet(
            title: isLoan
                ? "Record the Balance of \(account.name)" : "Record the Value of \(account.name)",
            action: isLoan ? "Save Balance" : "Save Value", save: save
        ) {
            FormRow(isLoan ? "Owed" : "Worth", field: "amount") {
                AmountFieldView(value: $record.amount, currency: account.currency)
            }
            FormRow("On", field: "day") {
                DateFieldView(value: $record.day, today: today, latest: today)
            }
            FormRow("Source (optional)", field: "source") {
                TextField(
                    "", text: $record.source.limited(to: ValueRecord.longestNote),
                    prompt: Text(isLoan ? "Lender statement" : "Appraisal")
                )
                .accessibilityLabel("Source (optional)")
            }
            HelpText(ValueRecord.help(isLoan: isLoan))
            if isLoan, account.hasFeed { HelpText(LoanBalance.followsLender) }
        }
        .frame(width: 460)
        .accessibilityIdentifier("value.record")
    }

    private func save() async throws {
        if let problem = record.problem(values) {
            throw FieldProblem(problem.field, problem.message)
        }
        try await UndoableWrite.irreversibly(in: window) {
            let answer = try await writer.record(record)
            say(answer.result(isLoan: isLoan, currency: account.currency, values))
        }
    }
}

/// By how much a value or a balance changed.
struct ValueChangeSheet: View {
    let account: AccountSettings
    let today: LedgerDay
    let writer: LoanPropertyWriter
    let window: NSWindow
    let say: (String) -> Void

    @State private var change: ValueChange
    @Environment(\.values) private var values

    init(
        account: AccountSettings, today: LedgerDay, writer: LoanPropertyWriter, window: NSWindow,
        say: @escaping (String) -> Void
    ) {
        self.account = account
        self.today = today
        self.writer = writer
        self.window = window
        self.say = say
        _change = State(initialValue: ValueChange(today: today))
    }

    private var isLoan: Bool { account.type == "loan" }

    var body: some View {
        FormSheet(
            title: isLoan
                ? "Change the Balance of \(account.name)" : "Change the Value of \(account.name)",
            action: "Save Change", save: save
        ) {
            FormRow("Change", field: "amount") {
                AmountFieldView(value: $change.amount, currency: account.currency)
            }
            FormRow("On", field: "day") {
                DateFieldView(value: $change.day, today: today, latest: today)
            }
            if !isLoan {
                Picker("What it is", selection: $change.kind) {
                    ForEach(["revaluation", "capital"], id: \.self) { kind in
                        Text(values.choice(.assetValueChange, kind)).tag(kind)
                    }
                }
                .accessibilityLabel("What it is")
            }
            FormRow("Note (optional)", field: "source") {
                TextField("", text: $change.source.limited(to: ValueRecord.longestNote))
                    .accessibilityLabel("Note (optional)")
            }
            HelpText(ValueChange.help(isLoan: isLoan))
            if isLoan, account.hasFeed { HelpText(LoanBalance.followsLender) }
        }
        .frame(width: 460)
        .accessibilityIdentifier("value.change")
    }

    private func save() async throws {
        if let problem = change.problem(values) {
            throw FieldProblem(problem.field, problem.message)
        }
        try await UndoableWrite.irreversibly(in: window) {
            let answer = try await writer.record(change)
            say(answer.result(isLoan: isLoan, currency: account.currency, values))
        }
    }
}

/// A date that need not be there: a tick, and the date it stands for.
struct OptionalDateField: View {
    let label: String
    @Binding var day: LedgerDay?
    let today: LedgerDay
    var latest: LedgerDay?
    /// What ticking it starts with.
    var start: LedgerDay?

    var body: some View {
        HStack(spacing: 6) {
            Toggle(
                "Set \(label)",
                isOn: Binding {
                    day != nil
                } set: {
                    day = $0 ? day ?? start ?? today : nil
                }
            )
            .labelsHidden()
            DateFieldView(
                value: Binding {
                    day ?? start ?? today
                } set: {
                    day = $0
                }, today: today,
                latest: latest
            )
            .disabled(day == nil)
            .environment(\.formField, FormFieldName(id: label, label: label))
        }
    }
}
