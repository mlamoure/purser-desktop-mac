import AppKit
import PurserKit
import SwiftUI

extension View {
    /// Shows a sheet that VoiceOver calls by its title.
    @discardableResult func present(
        _ title: String, in window: NSWindow, ended: (() -> Void)? = nil
    ) -> NSWindow {
        let sheet = present(in: window, ended: ended)
        sheet.contentView?.setAccessibilityLabel(title)
        return sheet
    }

    /// Shows a sheet with a secret in it.
    func presentPrivately(
        _ title: String, in window: NSWindow, ended: (() -> Void)? = nil
    ) {
        present(title, in: window, ended: ended).keepOffDisk()
    }
}

extension NSWindow {
    /// The system must not write what the window shows to disk to restore it.
    func keepOffDisk() {
        isRestorable = false
        disableSnapshotRestoration()
    }
}

/// Settings › General › Change Password…
struct ChangePasswordSheet: View {
    let account: YourAccount
    /// Called when the sheet is to give way to the one that takes a one-time code.
    let useCode: () -> Void
    /// Called when the password is changed.
    let signInAgain: () async -> Void

    @State private var current = ""
    @State private var new = ""
    @State private var again = ""
    @Environment(\.sheet) private var sheet

    private var hint: String? { PasswordWords.hint(current: current, new: new, again: again) }

    var body: some View {
        FormSheet(
            title: "Change Password", action: "Change Password", isReady: { _ in hint == nil },
            save: save
        ) {
            FormRow("Current password", field: "current") {
                field("Current password", $current, "password.current")
            }
            FormRow("New password", field: "new") {
                field("New password", $new, "password.new")
            }
            FormRow("New password again", field: "again") {
                field("New password again", $again, "password.again")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(hint ?? " ")
                    .font(.subheadline)
                    .accessibilityIdentifier("password.hint")
                    .accessibilityHidden(hint == nil)
                SettingHelp(PasswordWords.help)
                forgot
            }
        }
        .environment(\.settingHelpWidth, 340)
        .frame(width: 520)
    }

    /// One sentence, whose last words are the way to the sheet for the code.
    private var forgot: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(PasswordWords.forgot).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(PasswordWords.administrator + " ").foregroundStyle(.secondary)
                Button(PasswordWords.oneTimeCode) {
                    useCode()
                    sheet?.close()
                }
                .buttonStyle(.link)
                .help(ConnectWords.codeHelp)
                .accessibilityIdentifier("password.useCode")
                Text(".").foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        // The grey is on the words alone: on all of it, it would take the link's colour as well.
        .font(.subheadline)
    }

    private func field(_ label: String, _ text: Binding<String>, _ id: String) -> some View {
        SecureField("", text: text)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .frame(width: 220)
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
    }

    private func save() async throws {
        let others = try await account.changePassword(from: current, to: new)
        (current, new, again) = ("", "", "")
        AccessibilityNotification.Announcement(PasswordWords.changed(others: others)).post()
        // Once the sheet is gone.
        Task { await signInAgain() }
    }
}
