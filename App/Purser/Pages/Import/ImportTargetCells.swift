import AppKit
import PurserKit

/// The pop-ups in the rows of accounts, kept for as long as the table is: a table that shows its
/// rows again must not close a menu that is open.
@MainActor
final class ImportTargetCells {
    private var cells: [String: ImportTargetCell] = [:]

    func cell(for row: ImportAccountRow, in flow: ImportFlow) -> ImportTargetCell {
        let cell = cell(row.id)
        cell.show(
            label: "Into Purser account for \(row.account.label)", chosen: row.chosen,
            creates: row.creates, accounts: row.accounts, outcome: row.outcome,
            isEnabled: !flow.isLocked
        ) { [weak flow] in flow?.choose($0, for: row.account) }
        return cell
    }

    func cell(for row: ImportInvestmentRow, in flow: ImportFlow) -> ImportTargetCell {
        let cell = cell(row.id)
        cell.show(
            label: "Into Purser account for \(row.id)", chosen: row.chosen,
            creates: row.choices.filter { $0.choice == .create(type: "brokerage") },
            accounts: row.choices.filter { $0.choice != .create(type: "brokerage") },
            outcome: row.outcome, isEnabled: !flow.isLocked
        ) { [weak flow] in flow?.choose($0, for: row.account) }
        return cell
    }

    private func cell(_ id: String) -> ImportTargetCell {
        if let cell = cells[id] { return cell }
        let cell = ImportTargetCell()
        cells[id] = cell
        return cell
    }

    func open(_ row: ImportAccountRow) { cells[row.id]?.open() }
    func open(_ row: ImportInvestmentRow) { cells[row.id]?.open() }

    static func title(of row: ImportAccountRow) -> String {
        switch row.chosen {
        case .undecided: "Choose an Account…"
        case .leaveOut: "Leave Out"
        default: (row.creates + row.accounts).first { $0.choice == row.chosen }?.title ?? ""
        }
    }
}

/// A pop-up of where an account goes, and under it what that comes to.
final class ImportTargetCell: NSTableCellView {
    private let popUp = NSPopUpButton()
    private let words = NSTextField(labelWithString: "")
    private var choices: [ImportTargetChoice?] = []
    private var shown: [String] = []
    private var choose: (ImportTargetChoice) -> Void = { _ in }

    init() {
        super.init(frame: .zero)
        popUp.controlSize = .small
        popUp.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        popUp.target = self
        popUp.action = #selector(changed)
        popUp.autoenablesItems = false
        (popUp.cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingTail
        words.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        words.textColor = .secondaryLabelColor
        words.lineBreakMode = .byTruncatingTail
        addSubview(popUp)
        addSubview(words)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    func show(
        label: String, chosen: ImportTargetChoice, creates: [ImportAccountRow.Choice],
        accounts: [ImportAccountRow.Choice], outcome: String, isEnabled: Bool,
        choose: @escaping (ImportTargetChoice) -> Void
    ) {
        self.choose = choose
        popUp.setAccessibilityLabel(label)
        popUp.isEnabled = isEnabled
        words.stringValue = outcome
        words.toolTip = outcome
        words.isHidden = outcome.isEmpty
        var items: [(title: String, choice: ImportTargetChoice?)] = []
        if chosen == .undecided { items.append(("Choose an Account…", .undecided)) }
        items += creates.map { ($0.title, $0.choice) }
        if !accounts.isEmpty {
            items.append(("Your Accounts", nil))
            items += accounts.map { ($0.title, $0.choice) }
        }
        items.append(("", nil))
        items.append(("Leave Out", .leaveOut))
        if items.map(\.title) != shown || items.map(\.choice) != choices {
            shown = items.map(\.title)
            choices = items.map(\.choice)
            fill(items)
        }
        popUp.selectItem(at: choices.firstIndex(of: chosen) ?? -1)
        popUp.toolTip = popUp.titleOfSelectedItem
        needsLayout = true
    }

    private func fill(_ items: [(title: String, choice: ImportTargetChoice?)]) {
        // By hand: `addItem(withTitle:)` drops an earlier item of the same name.
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in items {
            if item.choice != nil {
                menu.addItem(NSMenuItem(title: item.title, action: nil, keyEquivalent: ""))
            } else if item.title.isEmpty {
                menu.addItem(.separator())
            } else {
                menu.addItem(.sectionHeader(title: item.title))
            }
        }
        popUp.menu = menu
    }

    func open() {
        if popUp.isEnabled { popUp.performClick(nil) }
    }

    /// Chooses as the person would, for tests.
    func pick(_ title: String) {
        guard let index = shown.firstIndex(of: title) else { return }
        popUp.selectItem(at: index)
        changed()
    }

    /// The table tells it when its row is selected.
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { words.textColor = Self.quiet(on: backgroundStyle) }
    }

    static func quiet(on style: NSView.BackgroundStyle) -> NSColor {
        style == .emphasized
            ? .quietOnSelection : .secondaryLabelColor
    }

    @objc private func changed() {
        let index = popUp.indexOfSelectedItem
        guard choices.indices.contains(index), let choice = choices[index] else { return }
        popUp.toolTip = popUp.titleOfSelectedItem
        choose(choice)
    }

    override func layout() {
        super.layout()
        let popUpSize = popUp.intrinsicContentSize
        let wordsHeight = words.stringValue.isEmpty ? 0 : words.intrinsicContentSize.height
        let top = bounds.midY + (popUpSize.height + wordsHeight) / 2
        popUp.frame = NSRect(
            x: 0, y: top - popUpSize.height, width: min(bounds.width, max(popUpSize.width, 150)),
            height: popUpSize.height)
        words.frame = NSRect(
            x: 2, y: top - popUpSize.height - wordsHeight, width: max(0, bounds.width - 4),
            height: wordsHeight)
    }
}
