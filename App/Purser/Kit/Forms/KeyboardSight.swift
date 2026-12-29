import AppKit

/// What Tab goes to is always in sight. The system scrolls to its own fields and not to a list, a
/// chart or a button of SwiftUI's further down a page, whose focus nobody would see.
@MainActor enum KeyboardSight {
    static func install() {
        _ = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.specialKey == .tab || event.specialKey == .backTab {
                // Once the key has done its work.
                Task { NSApp.keyWindow?.showFocus() }
            }
            return event
        }
    }
}

extension NSWindow {
    /// Scrolls to what has the keyboard, when it is not in sight.
    func showFocus() {
        guard let view = firstResponder as? NSView else { return }
        if let table = view as? NSTableView { return table.comeIntoSight() }
        // A field that is typed in is above the text view that has the keyboard.
        let shown = (view as? NSText).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : nil }
        let place = shown ?? view
        guard !(place is NSText) else { return }
        place.scrollIntoSight(place.bounds.insetBy(dx: 0, dy: -8))
    }
}

extension NSView {
    /// Shows a part of this view. The system moves only the scroll view next to it, and a wide table
    /// has one of its own inside the page's.
    func scrollIntoSight(_ part: NSRect) {
        var view = self
        var part = part
        while let around = view.enclosingScrollView {
            view.scrollToVisible(part)
            part = around.convert(part, from: view)
            view = around
        }
    }
}
