import PurserKit
import SwiftUI

/// A secret for as long as its sheet is open: the server gives it once, or until someone confirms
/// that it is stored. Nothing else may keep it.
@MainActor @Observable final class ShownSecret<Value: Sendable> {
    private(set) var value: Value?
    private(set) var wasCopied = false

    init(_ value: Value) { self.value = value }

    /// The person has it, so Return may close its sheet.
    func copied() { wasCopied = true }

    func forget() { value = nil }
}

/// A secret in full, to read or to select.
///
/// VoiceOver says the text when the person moves to it, and at no other time. It has no label of
/// its own: the system would then leave the value out.
struct SecretText: View {
    let text: String
    let id: String

    init(_ text: String, id: String) {
        self.text = text
        self.id = id
    }

    var body: some View {
        Text(verbatim: text)
            .font(.system(.subheadline, design: .monospaced))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 6))
            .accessibilityIdentifier(id)
    }
}
