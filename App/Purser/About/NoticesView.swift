import AppKit
import SwiftUI

/// The licences of the packages the app is built with. scripts/lib/notices.py writes the file into
/// the app at every build, from the packages of that build.
struct NoticesView: View {
    let text: String

    static let title = "Third-Party Notices"

    static func notices(in bundle: Bundle = .main) -> String {
        guard let file = bundle.url(forResource: "ThirdPartyNotices", withExtension: "txt"),
            let text = try? String(contentsOf: file, encoding: .utf8)  // local file
        else { return "The notices are missing from this copy of Purser." }
        return text
    }

    var body: some View {
        PlainTextView(text: text, label: Self.title)
            .frame(minWidth: 420, minHeight: 240)
    }

    static func show() {
        SmallWindow.show("notices", title: title, size: NSSize(width: 620, height: 520)) {
            NoticesView(text: notices())
        }
    }
}

/// A long text to read, select, search (⌘F) and copy.
private struct PlainTextView: NSViewRepresentable {
    let text: String
    let label: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.keepScrollBarsFromTab()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isEditable = false
        view.isRichText = false
        view.usesFindBar = true
        view.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        view.textColor = .labelColor
        view.textContainerInset = NSSize(width: 12, height: 12)
        view.string = text
        view.setAccessibilityLabel(label)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {}
}
