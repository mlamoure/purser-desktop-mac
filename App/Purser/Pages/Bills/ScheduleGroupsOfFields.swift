import PurserAPI
import PurserKit
import SwiftUI

/// The account, what it is called and how much.
struct ScheduleWhat: View {
    @Binding var form: ScheduleForm
    let categories: [ScheduleSheet.Account]
    let client: PurserClient?

    var body: some View {
        FormRow("Account", field: "account") {
            Picker("Account", selection: $form.account) {
                // An existing one keeps its account, which may be closed by now.
                if !form.openAccounts.contains(where: { $0.path == form.account }) {
                    Text(form.accountName).tag(form.account)
                }
                ForEach(form.openAccounts, id: \.path) { Text($0.name).tag($0.path) }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(form.existing != nil)
        }
        ScheduleCategory(form: $form, categories: categories)
        if !form.isTransfer {
            FormRow("Payee", field: "payee") {
                Explained(help: "What the transaction is called once it is matched.") {
                    PayeeTextField(text: $form.payee, account: form.account, client: client)
                }
            }
        }
        ScheduleMemo(form: $form)
        if form.card != nil { cardPayment }
        FormRow("Amount", field: "amount_type") {
            ChoicePicker("Amount", .amountType, ScheduleForm.amountTypes, $form.amountType)
        }
        if form.amountType == "estimated" {
            FormRow("Estimate basis", field: "estimate_basis") {
                ChoicePicker(
                    "Estimate basis", .estimateBasis, form.estimateBases, $form.estimateBasis)
            }
        }
        FormRow(
            form.amountType == "fixed" ? "Amount (negative = money out)" : "Fallback amount",
            field: "amount"
        ) {
            AmountFieldView(value: $form.amount, currency: form.currency)
        }
    }

    @ViewBuilder private var cardPayment: some View {
        FormRow("Card payment", field: "payment_amount") {
            Explained(help: form.statementWords) {
                Picker("Card payment", selection: $form.paymentAmount) {
                    Text("By the amount settings").tag(String?.none)
                    ForEach(ScheduleForm.paymentAmounts, id: \.self) { code in
                        PaymentAmountName(code: code).tag(String?.some(code))
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        }
        if form.paymentAmount != nil {
            FormRow("Later payments", field: "later_estimate") {
                ChoicePicker(
                    "Later payments", .laterEstimate, ScheduleForm.laterEstimates,
                    $form.laterEstimate)
            }
        }
        if form.averagesStatements {
            FormRow("Statements to average", field: "later_window") {
                NumberField(
                    label: "Statements to average", value: $form.laterWindow, range: 1...24)
            }
        }
    }
}

/// The category it is recorded in, or the account it moves money to.
struct ScheduleCategory: View {
    @Binding var form: ScheduleForm
    let categories: [ScheduleSheet.Account]

    var body: some View {
        FormRow("Category, or transfer to", field: "category") {
            CategoryFieldView(
                value: $form.target, list: form.categories(categories, amount: form.amount))
        }
    }
}

struct ScheduleMemo: View {
    @Binding var form: ScheduleForm

    var body: some View {
        FormRow("Memo", field: "memo") {
            TextField(
                "Memo", text: $form.memo.limited(to: ScheduleForm.longestMemo),
                prompt: Text("optional note, e.g. family plan")
            )
            .formText(width: 260)
        }
    }
}

private struct PaymentAmountName: View {
    let code: String
    @Environment(\.values) private var values

    var body: some View { Text(values.choice(.paymentAmount, code)) }
}

/// A payee, completed from the ones the ledger has.
struct PayeeTextField: View {
    @Binding var text: String
    let account: String
    let client: PurserClient?
    @State private var found: [String] = []

    var body: some View {
        TextField("Payee", text: $text, prompt: Text("Acme Gym"))
            .formText(width: 260)
            .textInputSuggestions(found.filter { $0 != text }, id: \.self) { payee in
                Text(payee).textInputCompletion(payee)
            }
            .task(id: text) {
                guard let client, !text.isEmpty else {
                    found = []
                    return
                }
                // The server asks for a pause before each question.
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                // Without suggestions a payee is typed in full.
                let payees = (try? await client.payees(like: text, on: account)) ?? []
                if !Task.isCancelled { found = payees }
            }
    }
}

/// How often it happens.
struct ScheduleRepeats: View {
    @Binding var form: ScheduleForm
    var cadences = Cadence.allCases

    var body: some View {
        FormRow("Repeats", field: "cadence") {
            Picker("Repeats", selection: $form.picker.cadence) {
                ForEach(cadences, id: \.self) { Text($0.label) }
            }
            .labelsHidden()
            .fixedSize()
        }
        if form.picker.cadence.hasWeekday {
            FormRow("Weekday", field: "weekday") {
                Picker("Weekday", selection: $form.picker.weekday) {
                    ForEach(Weekday.allCases, id: \.self) { Text($0.name) }
                }
                .labelsHidden()
                .fixedSize()
            }
        }
        if form.picker.cadence.hasDay {
            let label = isTwice ? "First day of month" : "Day of month (1–28)"
            FormRow(label, field: "day") {
                NumberField(label: label, value: $form.picker.day, range: 1...28)
            }
        }
        if isTwice {
            FormRow("Second day of month", field: "day2") {
                NumberField(
                    label: "Second day of month", value: $form.picker.secondDay, range: 1...28)
            }
        }
        if form.picker.cadence == .yearly {
            FormRow("Month (1–12)", field: "month") {
                NumberField(label: "Month (1–12)", value: $form.picker.month, range: 1...12)
            }
        }
        if form.picker.cadence == .custom {
            FormRow("Rule (RFC 5545 RRULE)", field: "rrule") {
                TextField(
                    "Rule", text: $form.picker.custom, prompt: Text("FREQ=MONTHLY;BYMONTHDAY=6,20")
                )
                .formText(width: 320)
            }
        }
    }

    private var isTwice: Bool { form.picker.cadence == .semimonthly }
}

/// When it happens.
struct ScheduleWhen: View {
    @Binding var form: ScheduleForm
    let today: LedgerDay

    var body: some View {
        ScheduleRepeats(form: $form)
        FormRow(form.isOnce ? "On" : "Starts from", field: "dtstart") {
            Explained(
                help: form.picker.cadence == .biweekly
                    ? "Every 2 weeks counts from here; use the last real occurrence." : nil
            ) {
                DateFieldView(value: $form.start, today: today)
            }
        }
        if !form.isOnce {
            FormRow("Ends", field: "ends") {
                Picker(
                    "Ends",
                    selection: Binding {
                        form.endsOn != nil
                    } set: {
                        form.endsOn = $0 ? form.endsOn ?? max(form.start, today) : nil
                    }
                ) {
                    Text("Never").tag(false)
                    Text("On a date").tag(true)
                }
                .labelsHidden()
                .fixedSize()
            }
            if let end = form.endsOn {
                FormRow("Last date", field: "ends_on") {
                    DateFieldView(
                        value: Binding {
                            end
                        } set: {
                            form.endsOn = $0
                        }, today: today)
                }
            }
        }
        FormRow("Date certainty", field: "date_type") {
            ChoicePicker("Date certainty", .dateType, ScheduleForm.dateTypes, $form.dateType)
        }
        Toggle("Enter automatically on the due date", isOn: $form.entersAutomatically)
            .toggleStyle(.checkbox)
    }
}
