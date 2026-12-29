import AppKit
import PurserKit
import SwiftUI

/// Which bank transaction is this entry's.
struct AttentionChoice: View {
    let entry: AttentionItem.Pairs.Entry
    let choose: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.label).fontWeight(.medium)
            Text(entry.row).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            RadioList(
                label: entry.label, titles: entry.choices, chosen: entry.chosen, choose: choose
            )
            .fixedSize()
            if let difference = entry.difference {
                HStack(spacing: 4) {
                    if entry.isLarge {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(
                            .readableOrange)
                    }
                    Text(difference)
                }
                .font(.subheadline)
            }
        }
    }
}

/// A holding with an old price: a newer one, of a day.
struct AttentionPrice: View {
    let price: AttentionItem.Price
    let item: AttentionItem
    let actions: AttentionActions

    @State private var close: Money?
    @State private var day: LedgerDay?
    @Environment(\.values) private var values

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(price.symbol).fontWeight(.medium)
                Text(price.facts).foregroundStyle(.secondary)
            }
            if let status = price.status {
                Label(status, systemImage: "checkmark").foregroundStyle(.secondary)
            } else if let last = actions.lastPriceDay {
                WrappingRow(spacing: 12) {
                    field("Price per share") {
                        AmountFieldView(
                            value: $close, currency: actions.currency(item), places: 10)
                        ReadingText(
                            close.map { values.asRead($0, currency: actions.currency(item)) })
                    }
                    field("Date") {
                        DateFieldView(
                            value: Binding {
                                day ?? last
                            } set: {
                                day = $0
                            },
                            today: actions.today ?? last, latest: last)
                    }
                    Button("Record Price") {
                        if let close {
                            actions.recordPrice(close, price.symbol, day ?? last, item)
                        }
                    }
                    // Return in the field, once there is a price in it.
                    .keyboardShortcut(isComplete(last) ? .defaultAction : nil)
                    .disabled(!isComplete(last))
                }
            }
        }
    }

    private func isComplete(_ last: LedgerDay) -> Bool {
        close.map { !$0.isNegative && !$0.isZero } == true && (day ?? last) <= last
    }

    private func field(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(label):")
            content().environment(\.formField, FormFieldName(id: label, label: label))
        }
    }
}

/// What a decision leaves to answer. Return is No Thanks.
struct AttentionFollowUp: View {
    let followUp: AttentionItem.FollowUp
    let item: AttentionItem
    let actions: AttentionActions

    @State private var text: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(followUp.question).fixedSize(horizontal: false, vertical: true)
            if let offer = followUp.text {
                TextField(
                    followUp.question,
                    text: Binding {
                        text ?? offer
                    } set: {
                        text = $0
                    },
                    prompt: nil
                )
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
                .onSubmit(add)
            }
            WrappingRow(spacing: 8) {
                ForEach(followUp.buttons) { button in
                    if button.isDefault {
                        Button(button.title) { press(button) }.buttonStyle(.borderedProminent)
                    } else {
                        Button(button.title) { press(button) }
                            .disabled(button.action == .addBankText && typed.isEmpty)
                    }
                }
            }
        }
        .frame(maxWidth: 640, alignment: .leading)
    }

    private var typed: String {
        (text ?? followUp.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func press(_ button: AttentionItem.Button) {
        button.action == .addBankText ? add() : actions.perform(button.action, item)
    }

    private func add() { if !typed.isEmpty { actions.addBankText(typed, item) } }
}
