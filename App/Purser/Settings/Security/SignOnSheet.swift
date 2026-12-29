import PurserKit
import SwiftUI

/// Settings › Security › Single sign-on. Its fields only work together, so they are saved together.
/// The secret is never read back: the field starts empty and replaces it only when filled.
struct SignOnSheet: View {
    static let title = "Single Sign-On"

    let isSecretSet: Bool
    let save: (SignOnDraft) async throws -> Void

    @State private var draft: SignOnDraft
    @FocusState private var isInIssuer: Bool

    init(settings: SignOnSettings, save: @escaping (SignOnDraft) async throws -> Void) {
        isSecretSet = settings.isSecretSet
        self.save = save
        _draft = State(initialValue: SignOnDraft(settings))
    }

    var body: some View {
        FormSheet(
            title: Self.title, action: "Save", isReady: isReady, save: send
        ) {
            FormRow("Issuer URL", field: "oidc_issuer") {
                field(
                    "Issuer URL", $draft.issuer,
                    prompt: "https://auth.example.com/application/o/purser/", id: "signon.issuer"
                )
                .focused($isInIssuer)
                .onAppear { isInIssuer = true }
            }
            FormRow("Client ID", field: "oidc_client_id") {
                field("Client ID", $draft.clientID, prompt: "", id: "signon.client")
            }
            FormRow("Client secret", field: "oidc_client_secret") {
                SecureField(
                    "", text: $draft.secret,
                    prompt: Text(
                        isSecretSet ? "enter a new secret to replace" : "client secret")
                )
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 320)
                .accessibilityLabel("Client secret, \(isSecretSet ? "set" : "not set")")
                .accessibilityIdentifier("signon.secret")
            }
            FormRow("Unknown users", field: "oidc_auto_provision") {
                Picker("Unknown users", selection: $draft.addsUnknown) {
                    ForEach([false, true], id: \.self) {
                        Text(verbatim: SignOnSettings.words(addsUnknown: $0)).tag($0)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("signon.unknown")
            }
        }
    }

    private func isReady(_ form: FormState) -> Bool { draft.hasChanges }

    private func send() async throws {
        try await save(draft)
        draft.secret = ""
    }

    private func field(
        _ label: String, _ text: Binding<String>, prompt: String, id: String
    ) -> some View {
        // With a title of its own VoiceOver would read the name twice.
        TextField("", text: text, prompt: Text(verbatim: prompt))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .frame(width: 320)
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
    }
}
