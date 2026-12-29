import PurserKit
import SwiftUI

/// The key with its fingerprint, and the box to tick once it is stored: in the sheet here and in the
/// setup of a new server.
struct EncryptionKeyFields: View {
    let shown: ShownSecret<EncryptionKey>
    @Binding var isStored: Bool

    var body: some View {
        if let key = shown.value {
            HStack {
                SecretText(key.value, id: "key.text")
                CopyButton(
                    title: "Copy", id: "key.copy", text: { shown.value?.value }, isSecret: true)
            }
            Text(verbatim: "Key fingerprint: \(key.fingerprint)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        Toggle("I have stored this key somewhere safe", isOn: $isStored)
            .accessibilityIdentifier("key.stored")
    }
}

/// The key of the server's encryption, to be stored somewhere safe. Once that is confirmed the
/// server never shows it again. Present it with `presentPrivately`.
///
/// Return never confirms it: a key pressed out of habit would end the only showing.
struct EncryptionKeySheet: View {
    static let title = "Record Your Encryption Key"

    let shown: ShownSecret<EncryptionKey>
    let confirm: () async throws -> Void

    @State private var isStored = false
    @State private var isSaving = false
    @State private var problem: ErrorWords?
    @Environment(\.sheet) private var sheet

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Self.title).font(.headline).accessibilityAddTraits(.isHeader)
                .sheetName(Self.title)
            Text(
                "Store this key in your password manager. Once you confirm, Purser never shows it "
                    + "again: it lives only in your deployment (PURSER_ENCRYPTION_KEY or its key "
                    + "file)."
            )
            .fixedSize(horizontal: false, vertical: true)
            EncryptionKeyFields(shown: shown, isStored: $isStored)
            if let problem { FailureView(words: problem) }
            HStack {
                if isSaving {
                    ProgressView().controlSize(.small).accessibilityLabel("Saving")
                }
                Spacer()
                Button("Cancel", role: .cancel, action: close)
                    .keyboardShortcut(.cancelAction)
                Button("Confirm Key Recorded", action: save)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Press ⌘Return to confirm")
                    .disabled(!isStored)
                    .accessibilityIdentifier("key.confirm")
            }
        }
        .disabled(isSaving)
        .padding(20)
        .frame(width: 500)
        // The window can close under the sheet: when the person is signed out, for example.
        .onDisappear(perform: shown.forget)
    }

    private func close() {
        shown.forget()
        sheet?.close()
    }

    private func save() {
        isSaving = true
        problem = nil
        Task {
            do {
                try await confirm()
                close()
            } catch is CancellationError {
            } catch {
                let words = ErrorWords(error)
                problem = words
                AccessibilityNotification.Announcement(words.sentence).post()
            }
            isSaving = false
        }
    }
}
