import AppKit

/// Purser's own choices in the print panel: every row or the selected ones, and a register's memos.
/// The panel shows them beside its preview, which follows them.
final class ReportAccessory: NSViewController, NSPrintPanelAccessorizing {
    private let hasSelection: Bool
    private let hasMemos: Bool
    private let onChange: (ReportChoices) -> Void

    /// Named for the panel, which watches them by key.
    @objc private(set) dynamic var selectedOnly: Bool
    @objc private(set) dynamic var showsMemos: Bool

    let all = NSButton(radioButtonWithTitle: "All Rows", target: nil, action: nil)
    let selected = NSButton(radioButtonWithTitle: "Selected Rows", target: nil, action: nil)
    let memos = NSButton(checkboxWithTitle: "Show Memos", target: nil, action: nil)

    init(
        _ choices: ReportChoices, hasSelection: Bool, hasMemos: Bool,
        onChange: @escaping (ReportChoices) -> Void
    ) {
        self.hasSelection = hasSelection
        self.hasMemos = hasMemos
        self.onChange = onChange
        selectedOnly = choices.selectedOnly
        showsMemos = choices.showsMemos
        super.init(nibName: nil, bundle: nil)
        // The panel's name for the group.
        title = "Purser"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    var choices: ReportChoices {
        ReportChoices(selectedOnly: selectedOnly, showsMemos: showsMemos)
    }

    override func loadView() {
        for button in [all, selected] {
            button.target = self
            button.action = #selector(choseRows)
        }
        memos.target = self
        memos.action = #selector(choseMemos)
        all.state = selectedOnly ? .off : .on
        selected.state = selectedOnly ? .on : .off
        selected.isEnabled = hasSelection
        memos.state = showsMemos ? .on : .off
        var rows: [[NSView]] = [
            [NSTextField(labelWithString: "Rows:"), all], [NSGridCell.emptyContentView, selected],
        ]
        if hasMemos { rows.append([NSGridCell.emptyContentView, memos]) }
        let grid = NSGridView(views: rows)
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 6
        grid.translatesAutoresizingMaskIntoConstraints = false
        let view = NSView()
        view.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
            grid.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
            grid.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            grid.leadingAnchor.constraint(
                greaterThanOrEqualTo: view.leadingAnchor, constant: 20),
        ])
        view.setFrameSize(view.fittingSize)
        self.view = view
    }

    @objc private func choseRows(_ sender: NSButton) {
        selectedOnly = sender === selected
        onChange(choices)
    }

    @objc private func choseMemos(_ sender: NSButton) {
        showsMemos = sender.state == .on
        onChange(choices)
    }

    // MARK: For the panel

    func localizedSummaryItems() -> [[NSPrintPanel.AccessorySummaryKey: String]] {
        var items: [[NSPrintPanel.AccessorySummaryKey: String]] = [
            [.itemName: "Rows", .itemDescription: selectedOnly ? "Selected Rows" : "All Rows"]
        ]
        if hasMemos {
            items.append([.itemName: "Show Memos", .itemDescription: showsMemos ? "On" : "Off"])
        }
        return items
    }

    func keyPathsForValuesAffectingPreview() -> Set<String> {
        [#keyPath(selectedOnly), #keyPath(showsMemos)]
    }
}
