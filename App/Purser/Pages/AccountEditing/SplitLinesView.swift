import AppKit
import PurserKit
import SwiftUI

/// A row's split while it is edited: its lines under the row, each field under its column.
@MainActor
final class SplitLinesView: NSView, ColumnAligned {
    /// What the lines ask of the page.
    struct Actions {
        var categories: () -> CategoryList
        var state: (SplitDraft.Line) -> SplitLineState?
        var backing: (SplitDraft.Line) async throws -> [BackingChoice]
        var release: (SplitLineState.Release) -> Void
        /// Saves, as Return does.
        var save: () -> Void
        /// The view is higher or lower, or has other fields.
        var resized: () -> Void
    }

    private(set) var draft: SplitDraft { didSet { if draft != oldValue { changed() } } }
    private let actions: Actions
    private let opened: SplitDraft
    private let currency: String
    private let values: Values
    /// Whether one line can take what the bank's amount turns out to differ by.
    private let takesDifference: Bool
    private var lines: [LineViews] = []
    private var columns: [String: ClosedRange<CGFloat>] = [:]

    private let addButton = NSButton(title: "Add Line", target: nil, action: nil)
    private let restButton = NSButton(
        title: "Put the Rest on Uncategorized", target: nil, action: nil)
    private let saveButton = NSButton(title: "Save Split", target: nil, action: nil)
    private let left = RowNote(labelWithString: "")

    private static let lineHeight: CGFloat = 26
    private static let stateHeight: CGFloat = 32
    private static let footHeight: CGFloat = 28

    init(
        _ draft: SplitDraft, currency: String, values: Values, takesDifference: Bool,
        actions: Actions
    ) {
        self.draft = draft
        opened = draft
        self.currency = currency
        self.values = values
        self.takesDifference = takesDifference
        self.actions = actions
        super.init(frame: .zero)
        for (button, action) in [
            (addButton, #selector(addLine)), (restButton, #selector(putRest)),
            (saveButton, #selector(save)),
        ] {
            button.controlSize = .small
            button.bezelStyle = .push
            button.target = self
            button.action = action
            addSubview(button)
        }
        left.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        left.alignment = .right
        addSubview(left)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Split lines")
        setAccessibilityHelp(
            "Lines are this row's share: negative is money out. An account in brackets moves money "
                + "to that account.")
        build()
        showLeft()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override var isFlipped: Bool { true }

    // MARK: Lines

    /// The transaction's amount changed, above the lines.
    func setTotal(_ total: Money?) { draft.total = total }

    /// Where the keyboard starts: the first line without a category, or the first.
    var firstField: NSView? {
        let place = draft.lines.firstIndex { $0.category.isEmpty } ?? 0
        return lines.indices.contains(place) ? lines[place].category : nil
    }

    private func build() {
        for view in lines.flatMap(\.views) { view.removeFromSuperview() }
        let old = Dictionary(uniqueKeysWithValues: lines.map { ($0.id, $0) })
        lines = draft.lines.enumerated().map { place, line in
            let views = old[line.id] ?? make(line)
            views.name(place + 1)
            for view in views.views { addSubview(view) }
            return views
        }
        for (views, line) in zip(lines, draft.lines) {
            views.show(line, state: actions.state(line))
        }
        needsLayout = true
    }

    private func make(_ line: SplitDraft.Line) -> LineViews {
        let views = LineViews(
            line, categories: actions.categories(), currency: currency, values: values)
        let id = line.id
        views.category.onChange = { [weak self] in self?.draft.setCategory($0 ?? "", of: id) }
        views.amount.onChange = { [weak self] in self?.draft.setAmount($0, of: id) }
        views.memo.onChange = { [weak self] in self?.draft.setMemo($0, of: id) }
        // The last line is what the others leave, until it is given an amount of its own.
        views.amount.onEditingEnd = { [weak self] in self?.fillLast(after: id) }
        views.more.menu?.delegate = views
        views.fill = { [weak self] in self?.fill($0, for: id) }
        return views
    }

    private func fillLast(after id: SplitDraft.Line.ID) {
        if draft.lines.last?.id != id { draft.fillLast() }
    }

    private func changed() {
        let height = fittingSize.height
        showLeft()
        if lines.map(\.id) != draft.lines.map(\.id) {
            build()
            actions.resized()
        } else {
            for (views, line) in zip(lines, draft.lines) {
                views.show(line, state: actions.state(line))
            }
            if fittingSize.height != height { actions.resized() }
        }
        needsLayout = true
    }

    private func showLeft() {
        left.stringValue = draft.leftWords(values, currency: currency)
        let isDone = draft.left?.isZero == true
        left.color = isDone ? .secondaryLabelColor : .readableRed
        restButton.isEnabled = !isDone && draft.left != nil
        saveButton.isEnabled = draft.problem == nil
        saveButton.toolTip = draft.problem
    }

    @objc private func addLine() {
        let id = draft.add()
        if let line = lines.first(where: { $0.id == id }) {
            window?.makeFirstResponder(line.category)
        }
    }

    @objc private func putRest() { draft.putRest() }
    @objc private func save() { actions.save() }

    // MARK: A line's menu

    private func fill(_ menu: NSMenu, for id: SplitDraft.Line.ID) {
        guard let line = draft[id], let views = lines.first(where: { $0.id == id }) else { return }
        if line.account != nil {
            menu.addItem(
                ActionItem("Bank Transactions…", isEnabled: line.wanted != nil) { [weak self] in
                    self?.showBankRows(of: line, at: views.more)
                })
        }
        if let release = actions.state(line)?.release {
            // It is made at once and the lines are read again: what is typed would be lost.
            let isUnchanged = draft == opened
            let item: ActionItem
            switch release {
            case .detach:
                item = ActionItem(release.title, isEnabled: isUnchanged) { [weak self] in
                    self?.actions.release(release)
                }
                item.toolTip = SplitLineState.detachHelp
            case .unmerge:
                item = ActionItem(release.title + "…", isEnabled: isUnchanged) { [weak self] in
                    self?.actions.release(release)
                }
            }
            if !isUnchanged { item.toolTip = "Save or cancel the other changes first." }
            menu.addItem(item)
        }
        if takesDifference {
            let item = ActionItem("Takes Any Difference", isEnabled: line.account == nil) {
                [weak self] in self?.draft.setTakesDifference(!line.takesDifference, of: id)
            }
            item.state = line.takesDifference ? .on : .off
            menu.addItem(item)
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem(
            ActionItem("Remove Line", isEnabled: draft.lines.count > 1) { [weak self] in
                self?.draft.remove(id)
            })
    }

    private func showBankRows(of line: SplitDraft.Line, at view: NSView) {
        let popover = NSPopover()
        popover.behavior = .transient
        let content = NSHostingController(
            rootView: BankRowsView(
                chosen: line.backing, state: actions.state(line)?.words,
                read: { [actions] in try await actions.backing(line) }
            ) { [weak self] in self?.draft.setBacking($0, of: line.id) })
        content.sizingOptions = [.preferredContentSize]
        popover.contentViewController = content
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
    }

    // MARK: Layout

    override var fittingSize: NSSize {
        let lines = lines.reduce(0) {
            $0 + Self.lineHeight + ($1.state.isHidden ? 0 : Self.stateHeight)
        }
        return NSSize(
            width: 400, height: lines + Self.footHeight + (leftHasOwnLine ? Self.leftHeight : 0))
    }

    private static let leftHeight: CGFloat = 20

    /// What is left stands between the buttons, or above them where they leave it no room.
    private var leftHasOwnLine: Bool {
        guard bounds.width > 0 else { return false }
        let places = places
        let needed = [addButton, restButton, left, saveButton].reduce(0) {
            $0 + $1.fittingSize.width + 8
        }
        return needed - 8 > places.edge - max(0, places.memoStart)
    }

    /// Where the lines' fields stand. A hidden column's field stands where the row has room.
    private var places:
        (
            category: ClosedRange<CGFloat>, amount: ClosedRange<CGFloat>, memoStart: CGFloat,
            memoEnd: CGFloat, edge: CGFloat
        )
    {
        let all = 0...max(bounds.width, 1)
        let category = columns["category"] ?? all.lowerBound...(all.upperBound * 0.6)
        let amount = columns["amount"] ?? (all.upperBound * 0.6)...(all.upperBound - 30)
        let memoEnd = min(category.lowerBound, amount.lowerBound) - 4
        let memoStart = min(columns["payee"]?.lowerBound ?? 0, max(0, memoEnd - 120))
        return (
            category, amount, memoStart, memoEnd, max(category.upperBound, amount.upperBound)
        )
    }

    func align(to columns: [String: ClosedRange<CGFloat>]) {
        self.columns = columns
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let (category, amount, memoStart, memoEnd, edge) = places
        let isBefore = category.upperBound <= amount.lowerBound
        var y: CGFloat = 0
        for line in lines {
            func place(_ view: NSView, _ from: CGFloat, _ to: CGFloat) {
                let height = view.fittingSize.height
                view.frame = NSRect(
                    x: from, y: y + (Self.lineHeight - height) / 2, width: max(0, to - from),
                    height: height)
            }
            line.memo.isHidden = memoEnd - memoStart < 40
            place(line.memo, memoStart, memoEnd)
            place(line.category, category.lowerBound, category.upperBound - 2)
            // The menu's button takes the end of the amount where nothing follows it.
            let hasRoom = bounds.width - edge >= 26
            let amountEnd = hasRoom || !isBefore ? amount.upperBound : amount.upperBound - 26
            place(line.amount, amount.lowerBound, amountEnd)
            place(
                line.more, hasRoom ? edge + 2 : amountEnd + 2,
                (hasRoom ? edge + 2 : amountEnd + 2) + 24)
            y += Self.lineHeight
            if !line.state.isHidden {
                line.state.frame = NSRect(
                    x: memoStart, y: y, width: max(0, edge - memoStart),
                    height: Self.stateHeight - 2)
                y += Self.stateHeight
            }
        }
        var x = max(0, memoStart)
        let hasOwnLine = leftHasOwnLine
        if hasOwnLine {
            left.frame = NSRect(x: x, y: y + 4, width: max(0, edge - x), height: 16)
            y += Self.leftHeight
        }
        for button in [addButton, restButton] {
            let size = button.fittingSize
            button.frame = NSRect(x: x, y: y + 4, width: size.width, height: size.height)
            x += size.width + 8
        }
        let size = saveButton.fittingSize
        saveButton.frame = NSRect(
            x: max(x, edge - size.width), y: y + 4, width: size.width, height: size.height)
        if !hasOwnLine {
            left.frame = NSRect(
                x: x, y: y + 7, width: max(0, saveButton.frame.minX - x - 8), height: 16)
        }
    }
}

/// The fields of one line.
@MainActor
private final class LineViews: NSObject, NSMenuDelegate {
    let id: SplitDraft.Line.ID
    let category: CategoryField
    let amount: AmountField
    let memo: MemoField
    let more = LineMenuButton()
    let state = RowNote(wrappingLabelWithString: "")
    var fill: ((NSMenu) -> Void)?
    var views: [NSView] { [memo, category, amount, more, state] }

    init(_ line: SplitDraft.Line, categories: CategoryList, currency: String, values: Values) {
        id = line.id
        category = CategoryField(
            value: line.category.isEmpty ? nil : line.category, list: categories)
        amount = AmountField(value: line.amount, currency: currency, values: values)
        memo = MemoField(line.memo)
        super.init()
        state.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        state.maximumNumberOfLines = 2
        state.lineBreakMode = .byTruncatingTail
        state.isSelectable = false
    }

    func name(_ number: Int) {
        category.setAccessibilityLabel("Line \(number) category or account")
        amount.setAccessibilityLabel("Line \(number) amount")
        memo.setAccessibilityLabel("Line \(number) memo")
        more.setAccessibilityLabel("Line \(number) actions")
    }

    func show(_ line: SplitDraft.Line, state: SplitLineState?) {
        // What the person is typing in is not written over.
        if category.value != line.category.nonblank, category.currentEditor() == nil {
            category.value = line.category.nonblank
        }
        if amount.value != line.amount, amount.currentEditor() == nil { amount.value = line.amount }
        let words = [state?.words, line.takesDifference ? "Takes any difference." : nil]
            .compactMap(\.self).joined(separator: " ")
        self.state.stringValue = words
        self.state.toolTip = words
        self.state.isHidden = words.isEmpty
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        // A pull-down button shows its first item as its own face.
        menu.addItem(NSMenuItem(title: "", action: nil, keyEquivalent: ""))
        menu.items[0].image = LineMenuButton.face
        menu.autoenablesItems = false
        fill?(menu)
    }
}

/// A line's memo, which tells of each change.
private final class MemoField: NSTextField {
    var onChange: ((String) -> Void)?

    init(_ text: String) {
        super.init(frame: .zero)
        stringValue = text
        placeholderString = "Memo"
        isEditable = true
        isSelectable = true
        isBezeled = true
        drawsBackground = true
        usesSingleLineMode = true
        cell?.isScrollable = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        onChange?(stringValue)
    }
}

/// What else a line can do. It is one of the line's fields: Tab stops at it, and Space opens it.
private final class LineMenuButton: NSPopUpButton {
    static let face = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)

    init() {
        super.init(frame: .zero, pullsDown: true)
        isBordered = false
        (cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.image = Self.face
        menu?.addItem(item)
        toolTip = "Line actions"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override var canBecomeKeyView: Bool { isEnabled && !isHiddenOrHasHiddenAncestor }
}

/// The bank transactions on a line's account that could be the line's: which of them it is matched to.
private struct BankRowsView: View {
    @State var chosen: Set<String>
    let state: String?
    let read: () async throws -> [BackingChoice]
    let change: (Set<String>) -> Void

    @State private var rows: [BackingChoice]?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(BackingChoice.heading)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            if let state { quiet(state) }
            if let problem {
                ProblemText(problem)
                Button("Try Again") { Task { await load() } }.controlSize(.small)
            } else if let rows {
                if rows.isEmpty { quiet(BackingChoice.none) }
                ForEach(rows) { row in
                    Toggle(isOn: binding(row.id)) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.date).foregroundStyle(.secondary)
                            Text(row.name).lineLimit(1)
                            if let note = row.note { Text(note).foregroundStyle(.secondary) }
                            Spacer()
                            Text(row.amount).monospacedDigit()
                        }
                    }
                    .accessibilityLabel(row.spoken)
                }
            } else {
                Text("Loading bank transactions…").foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 420, alignment: .leading)
        .task { await load() }
        .accessibilityIdentifier("account.split.bankRows")
    }

    private func quiet(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func binding(_ id: String) -> Binding<Bool> {
        Binding {
            chosen.contains(id)
        } set: { isOn in
            if isOn { chosen.insert(id) } else { chosen.remove(id) }
            change(chosen)
        }
    }

    private func load() async {
        problem = nil
        do { rows = try await read() } catch is CancellationError {
        } catch { problem = ErrorWords(error).sentence }
    }
}

extension String {
    fileprivate var nonblank: String? { isEmpty ? nil : self }
}
