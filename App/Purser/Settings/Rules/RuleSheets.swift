import PurserKit
import SwiftUI

/// What decides whether two transactions are the transfer a rule links.
struct TransferRuleSheet: View {
    @State var form: TransferRuleForm
    let accounts: [RulesModel.Account]
    let today: LedgerDay
    let save: (TransferRuleForm) async throws -> Void

    var body: some View {
        FormSheet(
            title: "Edit Transfer Rule", action: "Save",
            isReady: { form.problem == nil && !$0.hasTypedProblem },
            save: { try await save(form) }
        ) {
            account("One account", $form.one)
            account("The other account", $form.other)
            SettingHelp(TransferRuleForm.direction)
            Picker("Who", selection: $form.who) {
                Text("Any payee").tag(TransferRuleForm.Who.anyone)
                if let payee = form.payee {
                    Text(verbatim: "The payee \(payee) and its aliases")
                        .tag(TransferRuleForm.Who.payee)
                }
                Text("The payee starts with").tag(TransferRuleForm.Who.prefix)
            }
            .pickerStyle(.radioGroup)
            .accessibilityLabel("Who")
            if form.who == .prefix {
                TextField("Payee starts with", text: $form.prefix)
                    .accessibilityLabel("Payee starts with")
                problem("prefix")
            }
            FormRow("Amount", field: "amount") {
                AmountFieldView(value: $form.amount, currency: form.currency(accounts))
                SettingHelp("Blank: any")
            }
            TextField("Days apart", text: $form.days)
                .frame(maxWidth: 170)
                .accessibilityLabel("Days apart")
            problem("days")
            SettingHelp("0 to 14. Blank: your transfer window")
            LabeledContent("Starts on") {
                HStack {
                    Toggle(
                        "Has a first day",
                        isOn: Binding {
                            form.start != nil
                        } set: {
                            form.start = $0 ? today : nil
                        }
                    )
                    .labelsHidden()
                    DateFieldView(
                        value: Binding {
                            form.start ?? today
                        } set: {
                            form.start = $0
                        }, today: today
                    )
                    .environment(\.formField, FormFieldName(id: "start", label: "Starts on"))
                    .disabled(form.start == nil)
                    SettingHelp("Off: all history")
                }
            }
        }
        .frame(width: 480)
    }

    private func account(_ label: String, _ choice: Binding<String>) -> some View {
        Picker(label, selection: choice) {
            Text("Choose an account…").tag("")
            ForEach(accounts) { Text($0.name).tag($0.id) }
        }
        .accessibilityLabel(label)
    }

    @ViewBuilder private func problem(_ field: String) -> some View {
        if let problem = form.problem, problem.field == field { ProblemText(problem.message) }
    }
}

/// The links a rule made that still stand, each with its way back.
struct RuleLinksSheet: View {
    let rule: Rule
    let model: RulesModel
    let work: PaneWork

    @State private var links: [RuleLink]?
    @State private var failure: ErrorWords?
    @State private var isBusy = false
    @Environment(\.sheet) private var sheet
    @Environment(\.values) private var values

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Links This Rule Made").font(.headline).accessibilityAddTraits(.isHeader)
                .sheetName("Links This Rule Made")
            SettingHelp(rule.sentence)
            if let links {
                if links.isEmpty {
                    Text("No link it made stands now.").foregroundStyle(.secondary)
                } else {
                    ScrollView { grid(links) }.frame(
                        height: min(CGFloat(links.count) * 32 + 28, 280))
                }
            } else if failure == nil {
                ProgressView().controlSize(.small).accessibilityLabel("Loading")
            }
            if let failure { FailureView(words: failure) }
            HStack {
                Spacer()
                Button("Done") { sheet?.close() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .task { await read() }
    }

    private func grid(_ links: [RuleLink]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
            GridRow {
                Text("Date")
                Text("What")
                Text("Amount").gridColumnAlignment(.trailing)
                Text("")
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            ForEach(links) { link in
                GridRow {
                    Text(values.day(link.day))
                    Text(link.what)
                    Text(values.money(link.amount, currency: rule.currency)).monospacedDigit()
                    Button(link.button) { undo(link) }
                        .disabled(isBusy)
                        .accessibilityLabel(
                            Text(verbatim: "\(link.button), \(values.day(link.day))"))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func read() async {
        do { links = try await model.links(of: rule) } catch { failure = ErrorWords(error) }
    }

    private func undo(_ link: RuleLink) {
        isBusy = true
        failure = nil
        Task {
            do {
                try await work.commit { try await model.undo(link) }
                await read()
            } catch {
                failure = ErrorWords(error)
            }
            isBusy = false
        }
    }
}
