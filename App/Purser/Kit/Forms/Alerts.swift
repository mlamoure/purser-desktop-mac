import AppKit
import PurserKit

/// Questions and errors, as sheets on their window.
@MainActor
enum Alerts {
    /// Asks before `action`. Its button carries the action's name; Return does it only when it can
    /// be undone, and is Cancel otherwise. `keep` names what Cancel keeps: "Keep Split".
    static func confirm(
        _ question: String, detail: String?, action: String, keep: String = "Cancel",
        undoable: Bool, in window: NSWindow
    ) async -> Bool {
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = detail ?? ""
        let act = alert.addButton(withTitle: action)
        let cancel = alert.addButton(withTitle: keep)
        if !undoable {
            act.hasDestructiveAction = true
            act.keyEquivalent = ""
            cancel.keyEquivalent = "\r"
            // A button has one key, and Cancel must keep Escape.
            alert.accessoryView = EscapeKey { [weak cancel] in cancel?.performClick(nil) }
        }
        return await alert.beginSheetModal(for: window.frontSheet) == .alertFirstButtonReturn
    }

    /// Says what went wrong. `title` names what was tried, when the reason alone does not tell.
    static func show(_ error: any Error, title: String? = nil, in window: NSWindow) {
        let words = ErrorWords(error)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title ?? words.sentence
        alert.informativeText = title == nil ? "" : words.sentence
        alert.addButton(withTitle: "OK")
        if let details = words.details {
            alert.accessoryView = DetailsView(details) { [weak alert] in alert?.layout() }
        }
        alert.beginSheetModal(for: window.frontSheet)
    }
}

/// Does something on Escape, and shows nothing.
final class EscapeKey: NSView {
    private let action: () -> Void

    init(_ action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.charactersIgnoringModifiers == "\u{1B}" else { return false }
        action()
        return true
    }
}

/// Show Details, and under it the server's own text.
private final class DetailsView: NSStackView {
    private let text: NSTextField
    private let button: NSButton
    private let resized: () -> Void

    init(_ details: String, resized: @escaping () -> Void) {
        self.resized = resized
        text = NSTextField(wrappingLabelWithString: details)
        text.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        text.textColor = .secondaryLabelColor
        text.isSelectable = true
        text.preferredMaxLayoutWidth = 230
        text.isHidden = true
        button = NSButton(title: "Show Details", target: nil, action: nil)
        button.controlSize = .small
        button.bezelStyle = .push
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 6
        setViews([button, text], in: .top)
        button.target = self
        button.action = #selector(toggle)
        setFrameSize(fittingSize)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    @objc private func toggle() {
        text.isHidden.toggle()
        button.title = text.isHidden ? "Show Details" : "Hide Details"
        setFrameSize(fittingSize)
        resized()
    }
}
