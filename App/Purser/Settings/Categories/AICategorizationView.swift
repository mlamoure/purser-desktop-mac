import PurserKit
import SwiftUI

/// The AI Categorization part of the Categories pane: the provider, how much it may do, and what
/// Purser sends.
struct AICategorizationView: View {
    let pane: CategoriesPane
    @Environment(\.values) private var values

    var body: some View {
        if let ai = pane.model.ai {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SettingHelp(AISettings.help)
                    Form { settings(ai) }.formStyle(.columns).environment(\.settingHelpWidth, 530)
                    if ai.isOff { SettingHelp(AISettings.offNote) }
                    WhatIsSent(ai: ai, provider: ai.isOff ? "openai" : ai.provider)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Text("Loading…").foregroundStyle(.secondary).frame(maxHeight: .infinity)
        }
    }

    @ViewBuilder private func settings(_ ai: AISettings) -> some View {
        LabeledContent("Provider") {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(values.choice(.aiProvider, ai.provider))
                    if !ai.isOff, !ai.model.isEmpty {
                        Text(ai.model).foregroundStyle(.secondary)
                    }
                    Button("Change…", action: pane.showProvider)
                        .accessibilityLabel("Change Provider…")
                }
                if !ai.isOff { SettingHelp("API key: \(ai.hasKey ? "set" : "not set")") }
            }
        }
        LabeledContent("Daily limit") {
            VStack(alignment: .leading, spacing: 3) {
                AppliedField(
                    label: "Daily limit", value: String(ai.dailyLimit), unit: "transactions",
                    save: pane.save(limit:))
                if !ai.isOff, let status = pane.model.status {
                    Text(status.lines.joined(separator: " "))
                        .fixedSize(horizontal: false, vertical: true)
                }
                SettingHelp(AISettings.limitHelp)
            }
        }
        LabeledContent("Minimum confidence") {
            VStack(alignment: .leading, spacing: 3) {
                AppliedField(
                    label: "Minimum confidence", value: ai.confidence(values), unit: "%",
                    save: pane.save(confidence:))
                SettingHelp(AISettings.confidenceHelp)
            }
        }
    }
}

/// The server's own list of what goes to a model.
private struct WhatIsSent: View {
    let ai: AISettings
    let provider: String

    var body: some View {
        GroupBox("What Purser Sends") {
            VStack(alignment: .leading, spacing: 8) {
                let lists = ai.sent(to: provider)
                ForEach(lists.indices, id: \.self) { place in
                    Text(lists[place].lead)
                    ForEach(lists[place].items, id: \.self) { item in
                        Text(verbatim: "• \(item)").padding(.leading, 10).accessibilityLabel(item)
                    }
                }
                Text(AISettings.sentNote(provider))
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
    }
}

/// A provider with its address, model and key, which are saved together.
struct AIProviderSheet: View {
    @State var form: AIProviderForm
    let model: CategoriesModel
    let work: PaneWork

    @State private var found: (names: [String], words: String)?
    @State private var test: TestResult?
    @State private var failure: ErrorWords?
    @State private var isChecking = false
    @State private var note: String?
    /// An address nobody typed yet is not a mistake.
    @State private var hasTypedAddress = false
    @Environment(\.values) private var values

    var body: some View {
        FormSheet(
            title: "AI Provider", action: "Save",
            isReady: { _ in form.problem == nil && !isChecking },
            save: { try await work.commit { try await model.save(form) } }
        ) {
            Picker("Provider", selection: $form.provider) {
                ForEach(AISettings.providers, id: \.self) {
                    Text(values.choice(.aiProvider, $0)).tag($0)
                }
            }
            .accessibilityLabel("Provider")
            if !form.isOff {
                if form.hasAddress { address }
                key
                modelField
                TextField("Timeout (seconds)", text: $form.timeout)
                    .frame(maxWidth: 190)
                    .accessibilityLabel("Timeout (seconds)")
                problem("timeout")
                SettingHelp(AISettings.timeoutHelp)
                checks
                if let words = form.willSend(model.status) {
                    Text(words).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .environment(\.settingHelpWidth, 365)
        .frame(width: 540)
        .onChange(of: form) {
            // What a check said was about what the sheet held then.
            test = nil
            failure = nil
        }
        .onChange(of: form.address) { if !form.address.isEmpty { hasTypedAddress = true } }
        .onChange(of: form.provider) { hasTypedAddress = false }
    }

    @ViewBuilder private var address: some View {
        TextField(
            "Base URL", text: $form.address,
            prompt: Text(
                form.provider == "local" ? AISettings.localExample : AISettings.hostedAddress)
        )
        .accessibilityLabel("Base URL")
        if hasTypedAddress { problem("address") }
        SettingHelp(form.addressHelp)
    }

    @ViewBuilder private var key: some View {
        let isSet = model.ai?.hasKey == true
        LabeledContent(form.isKeyOptional ? "API key (optional)" : "API key") {
            HStack {
                SecureField(
                    "API key, \(isSet ? "set" : "not set")", text: $form.key,
                    prompt: Text(isSet ? "enter a new key to replace" : "not set")
                )
                .labelsHidden()
                if isSet { Button("Clear Key…", action: clear).disabled(isChecking) }
            }
        }
        problem("key")
        if let note { Text(note) }
        if isSet, let words = form.keyNote { SettingHelp(words) }
    }

    @ViewBuilder private var modelField: some View {
        LabeledContent("Model") {
            HStack {
                TextField(
                    "Model", text: $form.model,
                    prompt: Text(
                        form.provider == "local" ? "e.g. llama3.1:8b" : "e.g. gpt-4.1-mini")
                )
                .labelsHidden()
                if let found, !found.names.isEmpty {
                    Menu("Found") {
                        ForEach(found.names, id: \.self) { name in
                            Button(name) { form.model = name }
                        }
                    }
                    .fixedSize()
                    .accessibilityLabel("Models found")
                }
                Button("Find Models") {
                    check {
                        let answer = try await model.findModels(form)
                        found = answer
                    }
                }
                .disabled(isChecking)
            }
        }
        if let found {
            SettingHelp(
                found.words
                    + (found.names.isEmpty
                        ? "" : " Pick one from the Found menu or type a name."))
        }
    }

    @ViewBuilder private var checks: some View {
        HStack {
            Button("Test Connection") { check { test = try await model.test(form) } }
                .disabled(isChecking || form.problem != nil)
            if isChecking {
                ProgressView().controlSize(.small).accessibilityLabel("Checking")
            }
        }
        if let test { TestWords(result: test) }
        if let failure { FailureView(words: failure) }
    }

    @ViewBuilder private func problem(_ field: String) -> some View {
        if let problem = form.problem, problem.field == field { ProblemText(problem.message) }
    }

    private func check(_ act: @escaping () async throws -> Void) {
        guard !isChecking else { return }
        isChecking = true
        failure = nil
        test = nil
        Task {
            do { try await act() } catch { failure = ErrorWords(error) }
            isChecking = false
        }
    }

    private func clear() {
        work.ask(
            "Clear the saved API key?",
            detail: "Purser cannot show it again. A provider that needs one is not asked until you "
                + "enter a key.",
            action: "Clear Key"
        ) {
            check {
                try await work.commit { try await model.clearKey() }
                note = "Key cleared."
            }
        }
    }
}
