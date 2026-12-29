import SwiftUI

extension View {
    /// Names the sheet this view is all of. macOS tells VoiceOver no title of a sheet, only what is in
    /// it, so the name is on the view that fills the sheet.
    func sheetName(_ name: String) -> some View { background(SheetName(name: name)) }
}

private struct SheetName: NSViewRepresentable {
    let name: String

    func makeNSView(context: Context) -> Tag { Tag() }

    func updateNSView(_ tag: Tag, context: Context) { tag.name = name }

    final class Tag: NSView {
        var name = "" { didSet { apply() } }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        /// SwiftUI forgets the name when the sheet shows something else.
        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            Task { [weak self] in self?.apply() }
        }

        override func isAccessibilityElement() -> Bool { false }

        private func apply() {
            // Never a window that has a title of its own.
            guard let window, !window.styleMask.contains(.closable) else { return }
            window.contentView?.setAccessibilityLabel(name)
        }
    }
}
