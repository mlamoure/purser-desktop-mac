import AppKit
import SwiftUI

/// A certificate authority's fingerprint, exactly as `ConnectFlow` gives it: groups of four, eight
/// to a line, to compare by eye. It can be selected and copied, and VoiceOver says it by group.
final class FingerprintField: NSTextField {
    private static let line = Array(repeating: "0000", count: 8).joined(separator: " ")

    init(_ groups: String) {
        super.init(frame: .zero)
        stringValue = groups
        isEditable = false
        isSelectable = true
        isBordered = false
        drawsBackground = false
        font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        lineBreakMode = .byWordWrapping
        cell?.wraps = true
        // Nine groups never fit, whatever the edges of the text are.
        let text = (Self.line as NSString).size(withAttributes: [.font: font as Any]).width
        preferredMaxLayoutWidth = ceil(text) + 12
        setAccessibilityLabel("Fingerprint")
        setAccessibilityIdentifier("connect.fingerprint")
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: preferredMaxLayoutWidth).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override func accessibilityValue() -> String? { ConnectWords.spoken(fingerprint: stringValue) }
}

struct FingerprintView: NSViewRepresentable {
    let label: String
    let groups: String
    let id: String

    func makeNSView(context: Context) -> FingerprintField { FingerprintField(groups) }

    func updateNSView(_ field: FingerprintField, context: Context) {
        field.stringValue = groups
        field.setAccessibilityLabel(label)
        field.setAccessibilityIdentifier(id)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FingerprintField, context: Context)
        -> CGSize?
    { nsView.fittingSize }
}
