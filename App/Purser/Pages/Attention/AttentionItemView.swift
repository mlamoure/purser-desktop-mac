import PurserKit
import SwiftUI

/// An item: one line, or open, with what it compares and its buttons.
struct AttentionItemView: View {
    let item: AttentionItem
    let isOpen: Bool
    let actions: AttentionActions

    var body: some View {
        if !isOpen {
            summary
                .frame(height: AttentionList.lineHeight)
                // One sentence, and the Undo of a decided one beside it.
                .accessibilityElement(children: item.canUndo ? .contain : .ignore)
                .accessibilityLabel(item.spoken)
                .accessibilityAddTraits(item.canUndo ? [] : .isStaticText)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    summary
                    if item.status == nil { badges }
                }
                details
                if let problem = item.problem { ProblemText(problem) }
                if let followUp = item.followUp {
                    AttentionFollowUp(followUp: followUp, item: item, actions: actions)
                        .id(followUp.id)
                }
                if !item.buttons.isEmpty || !item.menu.isEmpty { buttons }
            }
            .environment(\.redWords, Color(nsColor: .redOnGrey))
            .disabled(item.isBusy)
            .padding(.vertical, 6)
            .padding(.bottom, 4)
        }
    }

    /// The open row is grey, and its secondary words stand on that.
    private var quiet: Color { isOpen ? .readableQuiet : .secondary }

    private var summary: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(item.title)
                .fontWeight(isOpen ? .semibold : .regular)
                .foregroundStyle(item.status == nil ? .primary : quiet)
                .lineLimit(1)
                .layoutPriority(1)
            if let status = item.status {
                Label(status, systemImage: "checkmark")
                    .foregroundStyle(quiet)
                    .lineLimit(isOpen ? nil : 1)
                    .help(status)
            } else {
                Text(item.facts)
                    .font(.subheadline)
                    .foregroundStyle(quiet)
                    .lineLimit(1)
                    .help(item.facts)
            }
            Spacer(minLength: 8)
            if item.isBusy { ProgressView().controlSize(.mini).accessibilityLabel("Working") }
            if item.canUndo {
                Button("Undo") { actions.perform(.undo, item) }
                    .controlSize(.small)
                    .disabled(item.isBusy)
                    .accessibilityLabel("Undo: \(item.title)")
            }
            if !isOpen, item.status == nil, let badge = item.badges.first(where: \.isWarning) {
                AttentionBadge(badge: badge)
            }
            if let amount = item.amount {
                SignedText(text: amount.text, isNegative: amount.isNegative)
                    .fontWeight(isOpen ? .semibold : .regular)
                    .accessibilityLabel(amount.spoken)
            }
        }
    }

    @ViewBuilder private var badges: some View {
        if !item.badges.isEmpty {
            WrappingRow(spacing: 12) {
                ForEach(item.badges, id: \.text) { AttentionBadge(badge: $0) }
            }
        }
    }

    @ViewBuilder private var details: some View {
        if item.status == nil, let comparison = item.comparison {
            AttentionComparison(comparison: comparison)
        }
        if let pairing = item.pairing {
            ForEach(pairing.entries) { entry in
                AttentionChoice(entry: entry) { bank in
                    actions.perform(.choose(entry: entry.id, bank: bank), item)
                }
            }
        }
        ForEach(Array(item.tables.enumerated()), id: \.offset) { _, table in
            AttentionGrid(table: table) { actions.perform(.go($0), item) }
        }
        if !item.lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(item.lines, id: \.text) { line in
                    AttentionSentence(line: line)
                }
            }
        }
        ForEach(item.prices) { price in
            AttentionPrice(price: price, item: item, actions: actions)
        }
    }

    private var buttons: some View {
        WrappingRow(spacing: 8) {
            ForEach(item.buttons) { button in
                if button.choices.isEmpty {
                    ActionButton(button: button) { actions.perform($0, item) }
                } else {
                    Menu(button.title) {
                        ForEach(button.choices) { choice in
                            Button(choice.title) { actions.perform(choice.action, item) }
                        }
                    }
                    .fixedSize()
                }
            }
            if !item.menu.isEmpty {
                MoreMenu(label: "More for \(item.title)") {
                    ForEach(item.menu) { button in
                        Button(button.title, role: button.isDestructive ? .destructive : nil) {
                            actions.perform(button.action, item)
                        }
                        .disabled(!button.isEnabled)
                    }
                }
            }
        }
    }
}

/// A button of the open item. The default one has the accent colour; the list runs it on Return,
/// so that Return in the sidebar or the search field decides nothing.
private struct ActionButton: View {
    let button: AttentionItem.Button
    let perform: (AttentionAction) -> Void

    var body: some View {
        let plain = Button(button.title) { perform(button.action) }
            .disabled(!button.isEnabled)
            .help(button.help ?? "")
        if button.isDefault {
            plain.buttonStyle(.borderedProminent).accessibilityHint("Return")
        } else {
            plain
        }
    }
}

/// An amount in the system's red below zero.
private struct SignedText: View {
    let text: String
    let isNegative: Bool
    @Environment(\.redWords) private var red

    var body: some View {
        Text(text)
            .monospacedDigit()
            .fixedSize()
            .foregroundStyle(isNegative ? AnyShapeStyle(red) : AnyShapeStyle(.primary))
    }
}

extension AttentionItem.Badge {
    fileprivate var isWarning: Bool { tone == .warning }
}

/// The words are grey and the sign has the colour, which the words alone could not carry.
private struct AttentionBadge: View {
    let badge: AttentionItem.Badge

    var body: some View {
        HStack(spacing: 4) {
            switch badge.tone {
            case .warning:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.readableOrange)
            case .good: Image(systemName: "checkmark.circle.fill").foregroundStyle(.readableGreen)
            case .plain, .quiet: EmptyView()
            }
            Text(badge.text).foregroundStyle(.readableQuiet)
        }
        .font(.subheadline)
        .fixedSize()
        .help(badge.help ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(badge.text)
        .accessibilityHint(badge.help ?? "")
    }
}

private struct AttentionSentence: View {
    let line: AttentionItem.Line

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if line.tone == .warning {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.readableOrange)
                    .accessibilityHidden(true)
            }
            Text(line.text)
                .foregroundStyle(line.tone == .quiet ? .readableQuiet : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .font(.subheadline)
        .frame(maxWidth: 640, alignment: .leading)
    }
}

/// The two sides, one under the other, and how far apart they are.
struct AttentionComparison: View {
    let comparison: AttentionItem.Comparison

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 4) {
                ForEach(Array(comparison.sides.enumerated()), id: \.offset) { _, side in
                    GridRow {
                        Text(side.name).foregroundStyle(.readableQuiet)
                        Text(side.date).monospacedDigit()
                        Text(side.text).lineLimit(2)
                        SignedText(text: side.amount, isNegative: side.isNegative)
                            .gridColumnAlignment(.trailing)
                    }
                }
            }
            if !comparison.difference.isEmpty {
                AttentionSentence(
                    line: .init(
                        text: comparison.difference, tone: comparison.isLarge ? .warning : .plain))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(comparison.spoken)
    }
}

/// A few rows with a header: a split's lines, the evidence.
private struct AttentionGrid: View {
    let table: AttentionItem.Table
    let go: (AttentionPlace) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title = table.title { Text(title).font(.subheadline.weight(.semibold)) }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 3) {
                GridRow {
                    ForEach(columns, id: \.self) { column in
                        Text(table.headers[column])
                            .font(.subheadline)
                            .foregroundStyle(.readableQuiet)
                            .gridColumnAlignment(alignment(column))
                    }
                }
                .accessibilityHidden(true)
                ForEach(Array(table.rows.enumerated()), id: \.offset) { index, row in
                    let place = table.places.indices.contains(index) ? table.places[index] : nil
                    GridRow {
                        ForEach(columns, id: \.self) { column in
                            cell(row[column], opening: column == columns.first ? place : nil)
                                .monospacedDigit()
                                .lineLimit(2)
                                .gridColumnAlignment(alignment(column))
                        }
                    }
                    .accessibilityElement(children: place == nil ? .combine : .contain)
                }
            }
        }
    }

    @ViewBuilder private func cell(_ text: String, opening place: AttentionPlace?) -> some View {
        if let place {
            Button(text) { go(place) }
                .buttonStyle(.link)
                .help("Open in Register")
                .accessibilityHint("Open in Register")
        } else {
            Text(text)
        }
    }

    /// Without those that say nothing in any row.
    private var columns: [Int] {
        table.headers.indices.filter { column in table.rows.contains { !$0[column].isEmpty } }
    }

    private func alignment(_ column: Int) -> HorizontalAlignment {
        table.amounts.contains(column) ? .trailing : .leading
    }
}
