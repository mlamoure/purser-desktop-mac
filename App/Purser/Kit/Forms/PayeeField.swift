import AppKit
import PurserKit
import SwiftUI

/// A payee: typing offers the names the server knows, and any other name is as good.
///
/// The system draws the list and moves through it: ↓ and ↑ choose, Return or a click takes the
/// name, Escape closes the list and keeps what was typed.
final class PayeeField: NSTextField {
    /// Called as the person types and when they take a name. Not when `value` is set.
    var onChange: ((String) -> Void)?
    /// Called when the person takes a name from the list.
    var onChoose: ((PayeeChoice) -> Void)?
    var onEditingEnd: (() -> Void)?

    /// Whose names it offers.
    var completion: PayeeCompletion { didSet { oldValue.close() } }
    private lazy var names = Names(self)

    init(value: String, completion: PayeeCompletion) {
        self.completion = completion
        super.init(frame: .zero)
        isEditable = true
        isSelectable = true
        isBezeled = true
        drawsBackground = true
        usesSingleLineMode = true
        cell?.isScrollable = true
        stringValue = value
        suggestionsDelegate = names
        delegate = names
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    var value: String {
        get { stringValue }
        set { if newValue != stringValue { stringValue = newValue } }
    }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        onChange?(stringValue)
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        completion.close()
        names.close()
        onEditingEnd?()
    }

    fileprivate func take(_ choice: PayeeChoice) {
        completion.close()
        names.close()
        stringValue = choice.payee
        currentEditor()?.selectedRange = NSRange(
            location: (choice.payee as NSString).length, length: 0)
        onChange?(choice.payee)
        onChoose?(choice)
    }

    private final class Names: NSObject, NSTextSuggestionsDelegate, NSTextFieldDelegate {
        typealias SuggestionItemType = PayeeChoice
        private weak var field: PayeeField?
        /// What the system still waits to hear, and shows as busy.
        private var pending: ((ItemResponse) -> Void)?

        init(_ field: PayeeField) { self.field = field }

        func textField(
            _ textField: NSTextField,
            provideUpdatedSuggestions responseHandler: @escaping (ItemResponse) -> Void
        ) {
            pending = responseHandler
            field?.completion.type(textField.stringValue) { [weak self] found in
                self?.answer(found)
            }
        }

        /// No names come any more.
        func close() { answer([]) }

        private func answer(_ found: [PayeeChoice]) {
            let handler = pending
            pending = nil
            handler?(
                ItemResponse(items: found.map { Item(representedValue: $0, title: $0.payee) }))
        }

        func textField(_ textField: NSTextField, textCompletionFor item: Item) -> String? {
            // The rest of a name is never put in by itself: another name is as good.
            nil
        }

        func textField(_ textField: NSTextField, didSelect item: Item) {
            field?.take(item.representedValue)
        }

        /// An Escape that comes here is not for the list: an open one takes it. macOS 26 would open
        /// the last list again, over and over, and nobody could leave the row.
        func control(
            _ control: NSControl, textView: NSTextView, doCommandBy selector: Selector
        ) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation) else { return false }
            return control.nextResponder?.tryToPerform(selector, with: nil) == true
        }
    }
}

struct PayeeFieldView: NSViewRepresentable {
    @Binding var value: String
    let completion: PayeeCompletion
    var onChoose: (PayeeChoice) -> Void = { _ in }

    func makeCoordinator() -> FieldReport { FieldReport() }

    func makeNSView(context: Context) -> PayeeField {
        PayeeField(value: value, completion: completion)
    }

    func updateNSView(_ field: PayeeField, context: Context) {
        let report = context.coordinator
        report.take(context.environment, for: field)
        field.isEnabled = context.environment.isEnabled
        field.value = value
        field.onChange = {
            value = $0
            report.changed(nil)
        }
        field.onChoose = onChoose
        field.onEditingEnd = { report.finished() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PayeeField, context: Context)
        -> CGSize?
    {
        CGSize(width: min(proposal.width ?? 260, 260), height: nsView.intrinsicContentSize.height)
    }

    static func dismantleNSView(_ field: PayeeField, coordinator: FieldReport) {
        coordinator.leaveForm()
    }
}
