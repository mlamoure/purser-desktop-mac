import AppKit
import PurserKit

/// A category, or an account a transfer goes to: typing completes a name, and ↓ opens them all as a
/// hierarchy.
final class CategoryField: NSComboBox {
    /// Called when the person chooses, with nil while the text is no choice. Not when `value` is set.
    var onChange: ((String?) -> Void)?
    var onEditingEnd: (() -> Void)?
    /// What is wrong with the text. An empty field has none.
    private(set) var problem: String?

    /// While what was chosen is being sent. The field keeps the keyboard, and nothing changes it.
    var isLocked = false

    var list: CategoryList {
        didSet {
            source.list = list
            reloadData()
            if currentEditor() == nil { show() }
        }
    }

    private let source: Source
    private var choice: String?
    private var selection: (any NSObjectProtocol)?

    init(value: String?, list: CategoryList) {
        self.list = list
        source = Source(list)
        choice = value
        super.init(frame: .zero)
        usesDataSource = true
        dataSource = source
        completes = true
        numberOfVisibleItems = 16
        usesSingleLineMode = true
        cell?.isScrollable = true
        show()
        // Observed, so that the delegate stays free for the table a field is in.
        selection = NotificationCenter.default.addObserver(
            forName: NSComboBox.selectionDidChangeNotification, object: self, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.chose() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit { selection.map(NotificationCenter.default.removeObserver) }

    /// What the server takes: a category's path, or `[account path]`.
    var value: String? {
        get { choice }
        set {
            guard newValue != choice else { return }
            choice = newValue
            show()
        }
    }

    override func textShouldBeginEditing(_ textObject: NSText) -> Bool {
        !isLocked && super.textShouldBeginEditing(textObject)
    }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        if isLocked { return show() }
        let text = stringValue.trimmingCharacters(in: .whitespaces)
        choice = list.choice(named: text)?.value
        problem = choice == nil && !text.isEmpty ? "Choose \(list.noun) from the list." : nil
        onChange?(choice)
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        if choice != nil { show() }
        onEditingEnd?()
    }

    private func chose() {
        // Once the combo box has written the list's text into the field.
        if isLocked {
            Task { [weak self] in self?.show() }
            return
        }
        let row = indexOfSelectedItem
        guard list.choices.indices.contains(row) else { return }
        let chosen = list.choices[row]
        guard chosen.value != choice || stringValue != chosen.label else { return }
        choice = chosen.value
        problem = nil
        // The combo box now writes the list's own indented text into the field.
        Task { [weak self] in
            guard let self, choice == chosen.value else { return }
            show()
            currentEditor()?.selectAll(nil)
        }
        onChange?(choice)
    }

    private func show() {
        problem = nil
        stringValue = choice.map { list.choice(for: $0).label } ?? ""
    }

    private final class Source: NSObject, NSComboBoxDataSource {
        var list: CategoryList

        init(_ list: CategoryList) { self.list = list }

        func numberOfItems(in comboBox: NSComboBox) -> Int { list.choices.count }

        func comboBox(_ comboBox: NSComboBox, objectValueForItemAt index: Int) -> Any? {
            guard list.choices.indices.contains(index) else { return nil }
            let choice = list.choices[index]
            // Its parents stand above it, so the plain name is enough here.
            return String(repeating: "\u{2003}", count: choice.depth) + choice.name
        }

        func comboBox(_ comboBox: NSComboBox, indexOfItemWithStringValue string: String) -> Int {
            guard let choice = list.choice(named: string) else { return NSNotFound }
            return list.choices.firstIndex(of: choice) ?? NSNotFound
        }

        func comboBox(_ comboBox: NSComboBox, completedString string: String) -> String? {
            list.completion(of: string)?.text
        }
    }
}
