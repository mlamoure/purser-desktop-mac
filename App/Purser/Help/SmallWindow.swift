import AppKit
import SwiftUI

/// A window of its own beside the main ones, for something to read: About, the shortcuts, the
/// notices. There is one of each, and asking for it again brings it to the front.
@MainActor
class SmallWindow: NSWindowController, NSWindowDelegate {
    private static var open: [String: SmallWindow] = [:]
    private let id: String

    init(_ id: String, title: String, size: NSSize?, content: some View) {
        self.id = id
        let host = NSHostingController(rootView: content)
        let window = NSWindow(contentViewController: host)
        window.styleMask = size == nil ? [.titled, .closable] : [.titled, .closable, .resizable]
        super.init(window: window)
        window.title = title
        window.setAccessibilityIdentifier(id)
        // VoiceOver meets the hosting view as a group, which has no name of its own.
        host.view.setAccessibilityLabel(title)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.fullScreenAuxiliary)
        window.delegate = self
        if let size { window.setContentSize(size) }
        window.center()
        if size != nil { window.setFrameAutosaveName(id) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// Without a `size` the window is as large as its content and cannot be resized.
    static func show(
        _ id: String, title: String, size: NSSize? = nil, content: () -> some View
    ) {
        let window = open[id] ?? SmallWindow(id, title: title, size: size, content: content())
        window.present()
    }

    func present() {
        Self.open[id] = self
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { Self.open[id] = nil }
}
