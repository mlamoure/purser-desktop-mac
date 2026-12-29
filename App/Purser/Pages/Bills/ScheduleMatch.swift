import PurserKit
import SwiftUI

/// The three things a bank transaction must agree on, and the account's recent ones held to them.
struct ScheduleMatch: View {
    @Binding var form: ScheduleForm
    let client: PurserClient?
    @State private var preview: MatchPreview?
    @State private var problem: String?
    @Environment(\.values) private var values

    var body: some View {
        FormRow("Bank text", field: "payee_match") {
            VStack(alignment: .trailing, spacing: 8) {
                Picker("Bank text", selection: $form.payeeMatch) {
                    ForEach(ScheduleForm.payeeMatches, id: \.self) { code in
                        Text(
                            code == "automatic"
                                ? form.automaticMatch : values.choice(.payeeMatch, code))
                    }
                }
                .labelsHidden()
                .fixedSize()
                if let words = values.lookedFor(form, preview) { FormHelp(words) }
                if form.payeeMatch == "contains" { texts }
                if form.payeeMatch == "equals" {
                    TextField(
                        "Bank text, exactly",
                        text: $form.exactText.limited(to: ScheduleForm.longestText)
                    )
                    .formText(width: 300)
                    .accessibilityLabel("Bank text, exactly")
                }
            }
        }
        FormRow("Amount", field: "amount_match") {
            VStack(alignment: .trailing, spacing: 8) {
                ChoicePicker(
                    "Amount to match", .amountMatch, ScheduleForm.amountMatches,
                    $form.amountMatch)
                if form.amountMatch == "within" { tolerance }
                if let words = values.accepted(form, preview) {
                    FormHelp(words).accessibilityIdentifier("schedule.accepted")
                }
            }
        }
        FormRow("Date", field: "match_days") {
            HStack {
                Text("Within")
                NumberField(
                    label: "Within days of the due date", value: $form.matchDays, range: 0...5)
                Text("days of the due date")
            }
        }
        recent
            .task(id: form.previewRequest) { await compare() }
    }

    // MARK: Bank texts

    @ViewBuilder private var texts: some View {
        ForEach(Array(form.texts.indices), id: \.self) { place in
            HStack {
                TextField(
                    "Bank text \(place + 1)",
                    text: text(place).text.limited(to: ScheduleForm.longestText)
                )
                .formText(width: 180)
                .accessibilityLabel("Bank text \(place + 1)")
                Toggle("Also inside a longer word", isOn: text(place).anywhere)
                    .toggleStyle(.checkbox)
                    .accessibilityLabel("Also inside a longer word, bank text \(place + 1)")
                Button("Remove bank text \(place + 1)", systemImage: "minus.circle") {
                    form.texts.remove(at: place)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Remove bank text \(place + 1)")
            }
        }
        let isFull = form.texts.count >= ScheduleForm.mostTexts
        Button("Add Text") { form.texts.append(BankText()) }
            .disabled(isFull)
            .help(
                isFull
                    ? "A scheduled transaction looks for at most \(ScheduleForm.mostTexts) texts."
                    : "")
    }

    /// The text may be gone while its field still is there.
    private func text(_ place: Int) -> Binding<BankText> {
        Binding {
            form.texts.indices.contains(place) ? form.texts[place] : BankText()
        } set: {
            if form.texts.indices.contains(place) { form.texts[place] = $0 }
        }
    }

    private var tolerance: some View {
        HStack {
            AmountFieldView(value: $form.withinAmount, currency: form.currency)
                .frame(width: 90)
                .environment(
                    \.formField,
                    FormFieldName(id: "within_amount", label: "Give or take, as an amount"))
            Text("or")
            AmountFieldView(value: $form.withinPercent, currency: "%")
                .frame(width: 70)
                .environment(
                    \.formField,
                    FormFieldName(id: "within_percent", label: "Give or take, as a percent"))
            Text("percent")
        }
    }

    // MARK: Recent bank transactions

    private var recent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Recent bank transactions on this account").font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let preview, preview.scanned > 0 {
                    Text("\(preview.matched) of \(preview.scanned) match")
                        .monospacedDigit()
                        .accessibilityIdentifier("schedule.matched")
                }
            }
            if let problem { ProblemText("Could not compare them: \(problem)") }
            if let preview {
                if preview.rows.isEmpty {
                    FormHelp("None in the last 180 days.")
                } else {
                    PreviewRows(rows: preview.rows, currency: form.currency)
                }
            } else if problem == nil, form.previewRequest != nil {
                FormHelp("Loading bank transactions…")
            }
        }
    }

    /// Asks once typing pauses. The last answer stays until the next one is here.
    private func compare() async {
        guard let client, let request = form.previewRequest else { return }
        try? await Task.sleep(for: .milliseconds(300))
        if Task.isCancelled { return }
        do {
            let answer = try await client.get(request, as: MatchPreview.self)
            if Task.isCancelled { return }
            preview = answer
            problem = nil
        } catch {
            if !Task.isCancelled { problem = ErrorWords(error).sentence }
        }
    }
}

private struct PreviewRows: View {
    let rows: [MatchPreview.Row]
    let currency: String
    @Environment(\.values) private var values

    var body: some View {
        Table(rows) {
            SwiftUI.TableColumn("Date") { row in
                Text(values.day(row.date)).monospacedDigit().foregroundStyle(style(row))
            }
            .width(105)
            SwiftUI.TableColumn("Bank text") { row in
                let words = row.bankWords
                HStack(spacing: 6) {
                    Text(words.text)
                    if let more = words.more {
                        Text(more).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .foregroundStyle(style(row))
                .help([words.text, words.more].compactMap(\.self).joined(separator: " "))
            }
            SwiftUI.TableColumn("Amount") { row in
                Text(values.money(row.amount, currency: currency))
                    .monospacedDigit()
                    .foregroundStyle(style(row))
                    .accessibilityLabel(values.spokenMoney(row.amount, currency: currency))
            }
            .width(90)
            .alignment(.trailing)
            SwiftUI.TableColumn("Verdict") { row in
                if row.matches {
                    Label(row.verdict, systemImage: "checkmark").foregroundStyle(.readableGreen)
                } else {
                    Text(row.verdict).foregroundStyle(.secondary).help(row.verdict)
                }
            }
            .width(min: 110, ideal: 200)
        }
        .tableStyle(.bordered)
        .frame(height: min(CGFloat(rows.count) * 24 + 34, 230))
        .accessibilityLabel("Recent bank transactions on this account")
    }

    private func style(_ row: MatchPreview.Row) -> HierarchicalShapeStyle {
        row.matches ? .primary : .secondary
    }
}
