import PurserKit
import SwiftUI

/// Settings › Users › +
struct AddUserSheet: View {
    static let title = "Add a User"

    let add: (String, ListedUser.Role) async throws -> Void

    @State private var email = ""
    @State private var role = ListedUser.Role.member
    @FocusState private var isAddressing: Bool
    @Environment(\.values) private var values

    /// What the server refuses is the address: it is taken, or is none.
    private func field(_ error: any Error) -> String? {
        if case PurserError.refused = error { "email" } else { nil }
    }

    private func isReady(_ form: FormState) -> Bool {
        !email.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func send() async throws { try await add(email, role) }

    var body: some View {
        FormSheet(
            title: Self.title, action: "Add User", field: field, isReady: isReady, save: send
        ) {
            FormRow("Email", field: "email") {
                // With a title of its own VoiceOver would read the name twice.
                TextField("", text: $email, prompt: Text(verbatim: "sam@example.com"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.emailAddress)
                    .frame(width: 240)
                    .focused($isAddressing)
                    .onAppear { isAddressing = true }
                    .accessibilityLabel("Email")
                    .accessibilityIdentifier("user.email")
            }
            FormRow("Role", field: "role") {
                Picker("Role", selection: $role) {
                    ForEach(ListedUser.Role.allCases, id: \.self) {
                        Text(verbatim: values.choice(.userRole, $0.rawValue)).tag($0)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("user.role")
            }
            SettingHelp(
                "You get a one-time code to give them. They choose their own password with it.")
        }
        .environment(\.settingHelpWidth, 240)
    }
}

/// The code for a new person or a reset password. It is not shown again, so only Done closes the
/// sheet: Escape does not, and Return only once the code was copied.
struct OneTimeCodeSheet: View {
    let shown: ShownSecret<IssuedCode>

    @Environment(\.sheet) private var sheet
    @Environment(\.values) private var values

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let code = shown.value { content(code) }
            HStack {
                Spacer()
                Button("Done", action: close)
                    .keyboardShortcut(shown.wasCopied ? .defaultAction : nil)
                    .accessibilityIdentifier("code.done")
            }
        }
        .padding(20)
        .frame(width: 460)
        // The window can close under the sheet: when the person is signed out, for example.
        .onDisappear(perform: shown.forget)
    }

    private func close() {
        shown.forget()
        sheet?.close()
    }

    @ViewBuilder private func content(_ code: IssuedCode) -> some View {
        Text(verbatim: code.title)
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .sheetName(code.title)
        HStack {
            SecretText(code.code, id: "code.text")
            CopyButton(
                title: "Copy Code", id: "code.copy", text: { shown.value?.code }, isSecret: true,
                onCopy: shown.copied)
        }
        Text(verbatim: code.handOver).fixedSize(horizontal: false, vertical: true)
        HStack {
            Text(verbatim: code.address)
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
            CopyButton(title: "Copy Address", id: "code.address.copy") { code.address }
                .controlSize(.small)
        }
        SettingHelp(code.explanation(values))
    }
}
