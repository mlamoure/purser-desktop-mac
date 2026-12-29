import AppKit
import PurserKit
import SwiftUI

/// Agents & API › Tokens › +
struct NewTokenSheet: View {
    let pane: TokensPane
    /// Given the value once the sheet is gone.
    let created: (OneTimeToken) -> Void
    @State private var new: NewToken

    init(pane: TokensPane, name: String = "", created: @escaping (OneTimeToken) -> Void) {
        self.pane = pane
        self.created = created
        var new = NewToken()
        new.name = name
        _new = State(initialValue: new)
    }

    var body: some View {
        FormSheet(
            title: "Create an API Token", action: "Create Token", isReady: { _ in new.hint == nil },
            save: save
        ) {
            SettingHelp(TokenWords.advice).padding(.bottom, 6)
            FormRow("Token name", field: "name") {
                TextField("", text: $new.name, prompt: Text("my-agent"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 260)
                    .accessibilityLabel("Token name")
                    .accessibilityIdentifier("token.name")
            }
            FormRow("Integration identity", field: "replaces") {
                Picker("Integration identity", selection: $new.replaces) {
                    Text(TokenWords.newIntegration).tag(String?.none)
                    ForEach(pane.model.tokens ?? []) {
                        Text(verbatim: TokenWords.replace($0.name)).tag(Optional($0.id))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 320, alignment: .leading)
                .accessibilityIdentifier("token.identity")
                if new.replaces != nil { SettingHelp(TokenWords.replaceHelp).frame(width: 320) }
            }
            FormRow("Scopes", field: "scopes") {
                ForEach(TokenScope.allCases, id: \.self) { scope in
                    VStack(alignment: .leading, spacing: 1) {
                        Toggle(scope.rawValue, isOn: has(scope))
                            .accessibilityIdentifier("token.scope.\(scope.rawValue)")
                            .accessibilityHint(scope.help)
                        SettingHelp(scope.help).frame(width: 320).padding(.leading, 20)
                    }
                }
            }
            FormRow("Expires", field: "expires") {
                Picker("Expires", selection: $new.expiry) {
                    ForEach(TokenExpiry.allCases, id: \.self) { Text($0.words).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("token.expires")
            }
            if let network = pane.settings.network {
                FormRow("MCP address", field: "address") {
                    HStack {
                        Text(verbatim: network.agentURL).textSelection(.enabled)
                        CopyButton(title: "Copy MCP URL", id: "token.address.copy") {
                            network.agentURL
                        }
                    }
                }
            }
            if let documents = pane.settings.network?.documents, !documents.isEmpty {
                FormRow("Documentation", field: "documents") {
                    HStack(spacing: 14) {
                        ForEach(documents, id: \.title) {
                            Link($0.title, destination: $0.address)
                        }
                    }
                }
            }
            Text(new.hint ?? " ")
                .font(.subheadline)
                .accessibilityHidden(new.hint == nil)
                .accessibilityIdentifier("token.hint")
        }
        .helpTopic(.agent)
        .environment(\.settingHelpWidth, 420)
        .frame(width: 620)
    }

    private func has(_ scope: TokenScope) -> Binding<Bool> {
        Binding {
            new.scopes.contains(scope)
        } set: {
            if $0 { new.scopes.insert(scope) } else { new.scopes.remove(scope) }
        }
    }

    private func save() async throws {
        let value = try await pane.model.create(new)
        // This sheet closes when the save returns; the value has one of its own.
        Task { created(value) }
    }
}

/// The value of a new token for as long as its sheet is open.
typealias ShownToken = ShownSecret<OneTimeToken>

/// The new token, shown exactly once, with how to connect an agent with it.
struct OneTimeTokenSheet: View {
    let shown: ShownToken
    let settings: ServerSettingsModel
    @State private var client = ClientSetup.Client.claudeCode
    @Environment(\.sheet) private var sheet

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("API Token").font(.headline).accessibilityAddTraits(.isHeader)
                .sheetName("API Token")
            if let token = shown.value {
                Text(TokenWords.once).fontWeight(.medium)
                HStack(alignment: .firstTextBaseline) {
                    SecretText(token.value, id: "token.value")
                    CopyButton(
                        title: "Copy Token", id: "token.copy", text: value, isSecret: true,
                        onCopy: shown.copied)
                }
                SettingHelp(TokenWords.pasted).accessibilityIdentifier("token.pasted")
                Divider()
                if let network = settings.network {
                    connect(ClientSetup(client, url: network.agentURL, token: token))
                } else if let problem = settings.networkProblem {
                    FailureView(words: problem)
                }
            }
            HStack {
                Spacer()
                // A Return too many on Create Token must not close the only showing.
                Button("Done", action: close)
                    .keyboardShortcut(shown.wasCopied ? .defaultAction : nil)
                    .accessibilityIdentifier("token.done")
            }
        }
        .padding(20)
        .frame(width: 600)
        // The window can close under the sheet: when the person is signed out, for example.
        .onDisappear(perform: shown.forget)
    }

    private func value() -> String? { shown.value?.value }

    private func close() {
        shown.forget()
        sheet?.close()
    }

    @ViewBuilder private func connect(_ setup: ClientSetup) -> some View {
        LabeledContent(TokenWords.connect) {
            Picker("Agent", selection: $client) {
                ForEach(ClientSetup.Client.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("token.client")
        }
        .fixedSize()
        ForEach(setup.steps.indices, id: \.self) { index in
            let step = setup.steps[index]
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: step.words).fixedSize(horizontal: false, vertical: true)
                if let docs = step.docs {
                    Link("Open the Docs", destination: docs).accessibilityIdentifier("token.docs")
                }
                if let snippet = step.snippet {
                    // Not every step has the token in it.
                    let hasToken = shown.value.map { snippet.contains($0.value) } ?? true
                    HStack(alignment: .top) {
                        SecretText(snippet, id: "token.step.\(index)")
                        CopyButton(
                            title: "Copy", id: "token.step.\(index).copy",
                            text: { shown.value == nil ? nil : snippet }, isSecret: hasToken
                        ) {
                            if hasToken { shown.copied() }
                        }
                    }
                }
            }
        }
        SettingHelp(setup.note)
        if let address = setup.address { SettingHelp(address) }
    }
}
