import PurserKit
import SwiftUI

/// The form for a target, or for what a holding is made of.
struct MixSheet: View {
    @Bindable var form: MixForm
    /// Makes a change in the window, one after another.
    let change: (@escaping @MainActor () async throws -> Void) async throws -> Void

    @Environment(\.values) private var values

    private var isHolding: Bool { if case .holding = form.subject { true } else { false } }

    var body: some View {
        FormSheet(
            title: form.title, action: "Save", isReady: { _ in form.isReady },
            save: { try await change(form.save) }
        ) {
            // Of a width of its own: the sheet does not make room for one that could be narrower.
            if let detail = form.detail { FieldNote(detail).frame(width: 300, alignment: .leading) }
            if isHolding {
                RadioList(
                    label: "Asset class",
                    titles: MixForm.whole.map { Self.all($0, values) } + ["A blend"],
                    chosen: form.choice.flatMap(Self.choices.firstIndex)
                ) { form.choice = Self.choices[$0] }
                .fixedSize()
                .accessibilityIdentifier("mix.choice")
            }
            if form.choice == .blend {
                ForEach(AssetClass.ofMixes, id: \.self) { share($0) }
                LabeledContent("Total") {
                    Text(form.totalWords(values)).monospacedDigit()
                        .foregroundStyle(form.addsUp ? .primary : .secondary)
                        .accessibilityIdentifier("mix.total")
                }
            }
            if form.isStored {
                SheetAction(isHolding ? "Clear" : "Clear Target") { try await change(form.clear) }
                    .controlSize(.small)
                    .accessibilityIdentifier("mix.clear")
            }
        }
        .helpTopic(.investments)
    }

    private static let choices = MixForm.whole.map(MixForm.Choice.all) + [.blend]

    /// `All US stocks`, `All bonds`
    private static func all(_ one: AssetClass, _ values: Values) -> String {
        let title = one.title(values)
        return "All \(one == .usStocks ? title : title.lowercased())"
    }

    private func share(_ one: AssetClass) -> some View {
        FormRow(one.title(values), field: one.rawValue) {
            HStack(spacing: 4) {
                TextField(
                    one.title(values),
                    text: Binding {
                        form.shares[one] ?? ""
                    } set: {
                        form.shares[one] = $0
                    }
                )
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 70)
                .accessibilityIdentifier("mix.\(one.rawValue)")
                Text("%").foregroundStyle(.secondary).accessibilityHidden(true)
                if form.isWrong(one) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.readableRed)
                        .accessibilityLabel("Enter numbers only")
                }
            }
        }
    }
}
