import PurserKit
import SwiftUI

/// The toolbar's Filter button and its popover. A change applies at once.
struct FilterButton: View {
    @Binding var filter: PageFilter
    let options: FilterOptions

    @Environment(\.values) private var values
    @Environment(\.isFilterPanel) private var isPanel
    @State private var isOpen = false

    var body: some View {
        if isPanel { FilterPanel(filter: $filter, options: options) } else { button }
    }

    @ViewBuilder private var button: some View {
        let count = filter.tokens(options).count
        Button {
            isOpen.toggle()
        } label: {
            Label("Filter", systemImage: "line.3.horizontal.decrease")
                .foregroundStyle(count > 0 ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
        }
        .help("Filter")
        .accessibilityValue(count > 0 ? values.count(count, "filter on", "filters on") : "")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            FilterPanel(filter: $filter, options: options)
        }
    }
}

extension EnvironmentValues {
    /// The toolbar's popover shows what the button opens, not the button.
    @Entry fileprivate var isFilterPanel = false
}

extension View {
    /// What the page puts in the toolbar's Filter item, for a toolbar that has no room for it or
    /// shows text only.
    @MainActor func filterPanel(_ values: Values, isButton: Bool = true) -> NSViewController {
        let panel = NSHostingController(
            rootView: padding(isButton ? 0 : 16)
                .environment(\.isFilterPanel, true).environment(\.values, values))
        panel.sizingOptions = .preferredContentSize
        return panel
    }
}

/// What is applied, under the toolbar. A click takes one away.
struct FilterTokens: View {
    @Binding var filter: PageFilter
    let options: FilterOptions

    @Environment(\.values) private var values

    var body: some View {
        let tokens = filter.tokens(options)
        if !tokens.isEmpty {
            WrappingRow(spacing: 6) {
                ForEach(tokens, id: \.self) { token in
                    let words = filter.words(token, options, values)
                    Button {
                        filter.remove(token)
                    } label: {
                        HStack(spacing: 4) {
                            Text(words).lineLimit(1)
                            Image(systemName: "xmark").imageScale(.small)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .help("Remove This Filter")
                    .accessibilityLabel("Remove filter: \(words)")
                }
            }
        }
    }
}

private struct FilterPanel: View {
    @Binding var filter: PageFilter
    let options: FilterOptions
    @State private var height: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let today = options.today {
                        DateRangeEditor(range: $filter.dates, today: today)
                    }
                    ForEach(options.choices) { choice in
                        ChoiceEditor(filter: $filter, choice: choice)
                    }
                    if let accounts = options.accounts {
                        AccountsEditor(
                            filter: $filter.accounts, part: .accounts, accounts: accounts)
                        AccountsEditor(filter: $filter.accounts, part: .types, accounts: accounts)
                        Text(
                            "An account must match each inclusion filter. Exclusions take priority."
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    height = $0
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            // As tall as what is in it, up to a height that fits a small display.
            .frame(height: min(height, 460))
            Divider()
            HStack {
                Spacer()
                Button("Clear Filters") { filter = PageFilter() }.disabled(filter.isEmpty)
            }
            .padding(12)
        }
        .frame(width: 300)
    }
}

private struct DateRangeEditor: View {
    @Binding var range: DayRange
    let today: LedgerDay
    /// A range that ends before it starts stays here, and is not applied.
    @State private var typed: DayRange

    init(range: Binding<DayRange>, today: LedgerDay) {
        _range = range
        self.today = today
        _typed = State(initialValue: range.wrappedValue)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Dates").font(.headline)
            Grid(alignment: .leading, verticalSpacing: 8) {
                end("From", \.start, first: today.monthStart)
                end("Through", \.end, first: today)
            }
            if let problem = typed.problem() { ProblemText(problem) }
        }
        .onChange(of: typed) { if typed.problem() == nil { range = typed } }
        // Clear Filters, or a token taken away.
        .onChange(of: range) { if typed.problem() == nil || range.isAny { typed = range } }
    }

    private func end(
        _ label: String, _ path: WritableKeyPath<DayRange, LedgerDay?>, first: LedgerDay
    ) -> some View {
        GridRow {
            Toggle(
                label,
                isOn: Binding {
                    typed[keyPath: path] != nil
                } set: {
                    typed[keyPath: path] = $0 ? first : nil
                })
            DateFieldView(
                value: Binding {
                    typed[keyPath: path] ?? first
                } set: {
                    typed[keyPath: path] = $0
                }, today: today
            )
            .environment(\.formField, FormFieldName(id: label, label: label))
            .disabled(typed[keyPath: path] == nil)
        }
    }
}

private struct ChoiceEditor: View {
    @Binding var filter: PageFilter
    let choice: FilterChoice

    var body: some View {
        if let list = choice.list {
            field {
                CategoryFieldView(value: $filter.choices[choice.id], list: list, prompt: "Any")
            }
        } else if choice.isPayee {
            field { PayeeFilterField(name: $filter.choices[choice.id]) }
        } else if choice.options.isEmpty {
            Toggle(
                choice.label,
                isOn: Binding {
                    filter.choices[choice.id] != nil
                } set: {
                    filter.choices[choice.id] = $0 ? FilterChoice.on : nil
                })
        } else {
            Picker(choice.label, selection: $filter.choices[choice.id]) {
                Text("Any").tag(String?.none)
                Divider()
                ForEach(choice.options, id: \.value) { Text($0.label).tag(String?.some($0.value)) }
            }
            // Outside a form the label beside a menu is not its name to VoiceOver.
            .accessibilityLabel(choice.label)
        }
    }

    private func field(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(choice.label).accessibilityHidden(true)
            content().environment(
                \.formField, FormFieldName(id: choice.id, label: choice.label))
        }
    }
}

/// The accounts, or their types, with a checkbox each.
private struct AccountsEditor: View {
    @Binding var filter: AccountFilter
    let part: AccountFilter.Part
    let accounts: [AccountFilter.Account]

    @Environment(\.values) private var values

    private struct Row: Identifiable {
        let id: String
        let label: String
    }

    var body: some View {
        let title = part == .accounts ? "Accounts" : "Account Types"
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Picker(title, selection: mode) {
                Text("All except").tag(AccountFilter.Mode.allExcept)
                Text("Only these").tag(AccountFilter.Mode.onlyThese)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            ForEach(groups, id: \.name) { group in
                VStack(alignment: .leading, spacing: 4) {
                    if part == .accounts {
                        Text(group.name).font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(group.rows) { row in
                        Toggle(row.label, isOn: isOn(row.id)).lineLimit(1)
                    }
                }
            }
        }
    }

    private var groups: [(name: String, rows: [Row])] {
        (AccountGroup.all + [.other]).compactMap { group in
            let own = accounts.filter { AccountGroup.of($0.type) == group }
            var rows = own.map { Row(id: $0.id, label: $0.label) }
            if part == .types {
                let types = Set(own.map(\.type))
                // In the group's order; a type of a later server comes last.
                let order =
                    group.types.filter(types.contains)
                    + types.subtracting(group.types).sorted()
                rows = order.map { Row(id: $0, label: values.choice(.accountType, $0)) }
            }
            return rows.isEmpty ? nil : (group.name, rows)
        }
    }

    private var mode: Binding<AccountFilter.Mode> {
        Binding {
            filter.mode(part)
        } set: {
            filter.setMode(part, $0, all: groups.flatMap(\.rows).map(\.id))
        }
    }

    private func isOn(_ key: String) -> Binding<Bool> {
        Binding {
            filter.isOn(part, key)
        } set: {
            filter.set(part, key, on: $0)
        }
    }
}

/// Lays its views out in lines, as words are.
struct WrappingRow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(of: subviews, width: proposal.width ?? .infinity)
        return CGSize(
            width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        for (view, frame) in zip(subviews, frames(of: subviews, width: bounds.width)) {
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(of subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var next = CGPoint.zero
        var lineHeight: CGFloat = 0
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if next.x > 0, next.x + size.width > width {
                next = CGPoint(x: 0, y: next.y + lineHeight + spacing)
                lineHeight = 0
            }
            frames.append(CGRect(origin: next, size: size))
            next.x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }
}
