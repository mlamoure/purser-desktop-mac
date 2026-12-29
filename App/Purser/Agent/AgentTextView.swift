import AppKit
import SwiftUI

/// Puts the keyboard in a message's text, now or as soon as it is in a window.
@MainActor
final class TextFocus {
    fileprivate weak var view: NSTextView? { didSet { if isWanted { take() } } }
    private var isWanted = false

    func take() {
        if let view, let window = view.window {
            isWanted = !window.makeFirstResponder(view)
            view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
        } else {
            isWanted = true
        }
    }

    fileprivate func arrived() { if isWanted { take() } }
}

/// A message being written. Return starts a line, ⌘Return sends, Escape leaves and Tab goes to the
/// next control.
struct AgentTextView: NSViewRepresentable {
    @Binding var text: String
    let label: String
    var placeholder = ""
    var hint: String?
    var identifier: String
    let focus: TextFocus
    let send: () -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = MessageTextView(frame: .zero)
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.font = .systemFont(ofSize: NSFont.systemFontSize)
        view.textColor = .labelColor
        view.textContainerInset = NSSize(width: 2, height: 5)
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.delegate = context.coordinator
        view.focus = focus
        view.setAccessibilityLabel(label)
        view.setAccessibilityHelp(hint)
        view.setAccessibilityIdentifier(identifier)
        let scroll = NSScrollView()
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.keepScrollBarsFromTab()
        scroll.documentView = view
        focus.view = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? MessageTextView else { return }
        context.coordinator.text = $text
        if view.string != text {
            view.string = text
            // The words before the change are not this text's to come back to.
            view.undoManager?.removeAllActions()
        }
        view.isEditable = context.environment.isEnabled
        view.textColor = context.environment.isEnabled ? .labelColor : .disabledControlTextColor
        view.placeholder = placeholder
        view.send = send
        view.cancel = cancel
        if focus.view !== view {
            view.focus = focus
            focus.view = view
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        /// The text's own, as a field has: in the window's, Undo Typing would stay in the Edit menu
        /// after the keyboard has left, and a saved change would forget what was typed.
        private let typing = UndoManager()
        init(text: Binding<String>) { self.text = text }

        func undoManager(for view: NSTextView) -> UndoManager? { typing }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            text.wrappedValue = view.string
        }
    }
}

private final class MessageTextView: NSTextView {
    var send: () -> Void = {}
    var cancel: () -> Void = {}
    weak var focus: TextFocus?
    var placeholder = "" {
        didSet {
            if placeholder == oldValue { return }
            setAccessibilityPlaceholderValue(placeholder)
            needsDisplay = true
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { focus?.arrived() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let keys = event.modifierFlags.intersection([.command, .option, .control, .shift])
        // Return, and Enter on the keypad.
        if keys == .command, [36, 76].contains(event.keyCode), window?.firstResponder === self {
            send()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { cancel() }
    override func insertTab(_ sender: Any?) { window?.selectNextKeyView(sender) }
    override func insertBacktab(_ sender: Any?) { window?.selectPreviousKeyView(sender) }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let padding = textContainer?.lineFragmentPadding ?? 0
        let place = NSPoint(
            x: textContainerOrigin.x + padding, y: textContainerOrigin.y)
        placeholder.draw(
            at: place,
            withAttributes: [
                .font: font ?? .systemFont(ofSize: NSFont.systemFontSize),
                .foregroundColor: NSColor.placeholderTextColor,
            ])
    }
}
