import PurserKit
import SwiftUI

/// Sets a password with a one-time code: for someone who forgot theirs, and for someone new who
/// never had one. Present it with `presentPrivately`.
struct ResetSheet: View {
    static let title = "Set Your Password"
    /// What the sheet's margins and its longest label leave.
    private static let helpWidth: CGFloat = 320

    /// The server's help page, once it is known.
    let help: () -> URL?
    let set: (PasswordReset) async throws -> Void
    @State private var reset: PasswordReset
    @State private var refusals = 0
    @FocusState private var isInCode: Bool

    /// `email` is that of whoever is signed in.
    init(
        help: @escaping () -> URL?, email: String = "",
        set: @escaping (PasswordReset) async throws -> Void
    ) {
        self.help = help
        self.set = set
        _reset = State(initialValue: PasswordReset(email: email))
    }

    var body: some View {
        FormSheet(
            title: Self.title, action: "Set Password", isReady: { _ in reset.hint == nil },
            save: save
        ) {
            FormRow("Email", field: "email") {
                TextField("", text: $reset.email)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .frame(width: 260)
                    .accessibilityLabel("Email")
                    .accessibilityIdentifier("reset.email")
            }
            FormRow("One-time code", field: "code") {
                TextField("", text: $reset.code, prompt: Text(verbatim: "XXXX-XXXX-XXXX-XXXX"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .frame(width: 260)
                    .focused($isInCode)
                    .accessibilityLabel("One-time code")
                    .accessibilityIdentifier("reset.code")
            }
            FormRow("New password (8+ characters)", field: "new") {
                password("New password (8+ characters)", $reset.new, "reset.new")
            }
            FormRow("New password again", field: "again") {
                password("New password again", $reset.again, "reset.again")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(reset.hint ?? " ")
                    .font(.subheadline)
                    .accessibilityIdentifier("reset.hint")
                    .accessibilityHidden(reset.hint == nil)
                SettingHelp(SetupWords.resetHelp)
                SettingHelp(SetupWords.resetSource)
                CommandLine(SetupWords.resetCommand, id: "reset.command")
                if let help = help() {
                    Link("Step-by-Step Help", destination: help)
                        .font(.subheadline)
                        .accessibilityIdentifier("reset.help")
                }
                SettingHelp(SetupWords.resetConsequence)
            }
            .frame(width: Self.helpWidth, alignment: .leading)
        }
        .helpTopic(.connect)
        .environment(\.settingHelpWidth, Self.helpWidth)
        .frame(width: 560)
        // A refusal empties everything but the email, and that may be filled in from the start.
        .task(id: refusals) { if !reset.email.isEmpty { await $isInCode.take(true) } }
        // Cancelled, done, or the window closed under it.
        .onDisappear { reset = PasswordReset() }
    }

    private func password(_ label: String, _ text: Binding<String>, _ id: String) -> some View {
        SecureField("", text: text)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .frame(width: 260)
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
    }

    private func save() async throws {
        let sent = reset
        reset.forgetSecrets()
        do { try await set(sent) } catch {
            refusals += 1
            throw error
        }
    }
}

/// A command to run on the server, with a button to copy it.
struct CommandLine: View {
    let command: String
    let id: String

    init(_ command: String, id: String) {
        self.command = command
        self.id = id
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(verbatim: command)
                .font(.system(.subheadline, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(id)
            CopyButton(title: "Copy", id: "\(id).copy") { command }
                .controlSize(.small)
                .accessibilityHint(Text(verbatim: command))
        }
    }
}
