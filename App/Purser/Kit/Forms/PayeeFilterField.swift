import AppKit
import PurserKit
import SwiftUI

extension EnvironmentValues {
    /// Where the payees come from that a filter offers.
    @Entry var payeeNames: PayeeNames?
}

/// The payees a typed text may mean, as the server ranks them.
struct PayeeNames: Sendable {
    let client: PurserClient

    func callAsFunction(_ typed: String) async -> [String] { await client.payees(typed) }
}

/// One of the household's payees, to narrow a list to. It applies when a name is chosen, or on
/// Return, not at each letter.
struct PayeeFilterField: NSViewRepresentable {
    @Binding var name: String?
    @Environment(\.payeeNames) private var names

    func makeNSView(context: Context) -> PayeeCombo { PayeeCombo() }

    func updateNSView(_ field: PayeeCombo, context: Context) {
        if let label = context.environment.formField?.label { field.setAccessibilityLabel(label) }
        field.names = names
        field.onChoose = { name = $0 }
        if field.currentEditor() == nil || field.chosen != name { field.chosen = name }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PayeeCombo, context: Context) -> CGSize?
    {
        CGSize(width: min(proposal.width ?? 260, 260), height: nsView.intrinsicContentSize.height)
    }
}

final class PayeeCombo: NSComboBox {
    var names: PayeeNames? {
        // The most used ones, for a list that is opened before anything is typed.
        didSet { if reading == nil { read("", at: .zero) } }
    }
    var onChoose: (String?) -> Void = { _ in }
    var chosen: String? {
        didSet { stringValue = chosen ?? "" }
    }

    private var reading: Task<Void, Never>?
    private var selection: (any NSObjectProtocol)?

    init() {
        super.init(frame: .zero)
        completes = false
        numberOfVisibleItems = 8
        usesSingleLineMode = true
        cell?.isScrollable = true
        placeholderString = "Any"
        selection = NotificationCenter.default.addObserver(
            forName: NSComboBox.selectionDidChangeNotification, object: self, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.picked() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    isolated deinit {
        reading?.cancel()
        selection.map(NotificationCenter.default.removeObserver)
    }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        read(stringValue, at: .milliseconds(150))
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        let typed = stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        choose(typed.isEmpty ? nil : typed)
    }

    private func picked() {
        let place = indexOfSelectedItem
        guard place >= 0, let name = itemObjectValue(at: place) as? String else { return }
        choose(name)
    }

    private func choose(_ name: String?) {
        guard name != chosen else { return }
        chosen = name
        onChoose(name)
    }

    private func read(_ typed: String, at pause: Duration) {
        reading?.cancel()
        guard let names else { return }
        reading = Task { [weak self] in
            try? await Task.sleep(for: pause)
            if Task.isCancelled { return }
            let found = await names(typed.trimmingCharacters(in: .whitespacesAndNewlines))
            // The answer to an earlier text comes too late.
            guard !Task.isCancelled, let self else { return }
            removeAllItems()
            addItems(withObjectValues: found)
        }
    }
}
