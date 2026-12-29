import PurserKit
import SwiftUI

/// What the buttons of the list do. The Overview can show an item with them too.
struct AttentionActions {
    /// The last day a price can be of, and the ledger's today.
    var lastPriceDay: LedgerDay?
    var today: LedgerDay?
    var currency: (AttentionItem) -> String = { _ in Values.unknownCurrency }
    var perform: (AttentionAction, AttentionItem) -> Void = { _, _ in }
    var addBankText: (String, AttentionItem) -> Void = { _, _ in }
    var recordPrice: (Money, String, LedgerDay, AttentionItem) -> Void = { _, _, _, _ in }
    var confirmSmall: (AttentionSection) -> Void = { _ in }
    var dismissAll: (AttentionSection) -> Void = { _ in }
    var showMore: (String) -> Void = { _ in }
    var tryAgain: () -> Void = {}
}

/// One row of the list.
struct AttentionLineView: View {
    let line: AttentionList.Line
    let actions: AttentionActions
    /// Right under what already keeps its distance.
    var isFirst = false

    var body: some View {
        switch line {
        case .note(let text): Text(text).foregroundStyle(.secondary).padding(.vertical, 6)
        case .heading(let section):
            AttentionHeading(section: section, actions: actions).padding(.top, isFirst ? 0 : 18)
        case .message(_, let message):
            HStack(spacing: 8) {
                Text(message.text).foregroundStyle(.secondary)
                if message.canTryAgain {
                    Button("Try Again", action: actions.tryAgain).controlSize(.small)
                }
            }
            .padding(.vertical, 5)
        case .item(let item, let isOpen):
            AttentionItemView(item: item, isOpen: isOpen, actions: actions)
        case .more(let type, let count):
            Button("Show \(min(count, 100)) More") { actions.showMore(type) }
                .buttonStyle(.link)
                .padding(.vertical, 5)
        }
    }
}

/// A type: its name, how many there are, what it is, and what acts on all of it.
private struct AttentionHeading: View {
    let section: AttentionSection
    let actions: AttentionActions

    @Environment(\.values) private var values

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if section.isProblem {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.readableOrange)
                    }
                    Text(section.title).font(.headline)
                    Text("\(section.count)").foregroundStyle(.secondary).monospacedDigit()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "\(section.isProblem ? "Problem: " : "")\(section.title), "
                        + values.count(section.count, "item", "items")
                )
                .accessibilityAddTraits(.isHeader)
                Spacer()
                if section.isBusy {
                    ProgressView().controlSize(.small).accessibilityLabel("Working")
                }
                if section.bulkCount > 0 {
                    Button("Confirm \(section.bulkCount) with Small Differences") {
                        actions.confirmSmall(section)
                    }
                    .controlSize(.small)
                    .disabled(section.isBusy)
                }
                if section.canDismissAll {
                    MoreMenu(label: "More for \(section.title)") {
                        Button("Dismiss All…", role: .destructive) { actions.dismissAll(section) }
                    }
                    .controlSize(.small)
                    .disabled(section.isBusy)
                }
            }
            Text([section.help, section.detail].compactMap(\.self).joined(separator: " "))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 720, alignment: .leading)
            if let status = section.status { Text(status).font(.subheadline) }
            if let problem = section.problem { ProblemText(problem) }
        }
        .padding(.bottom, 6)
    }
}

/// The ⋯ button.
struct MoreMenu<Content: View>: View {
    var label = "More"
    @ViewBuilder let content: Content

    var body: some View {
        Menu {
            content
        } label: {
            // As tall as a line of text, and so the button as its neighbours.
            Text(Image(systemName: "ellipsis"))
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
        .accessibilityLabel(label)
    }
}
