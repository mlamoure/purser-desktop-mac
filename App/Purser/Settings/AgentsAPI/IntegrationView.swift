import PurserKit
import SwiftUI

/// Agents & API › Agent Purser UI Integration: how the agent shows in Purser. A member reads it.
struct IntegrationView: View {
    let pane: AgentsAPIPane
    private var model: AgentIntegrationModel { pane.integration }

    var body: some View {
        if let now = model.integration {
            Form {
                Group {
                    settings(now)
                }
                .disabled(!pane.isAdministrator)
                Divider().padding(.vertical, 8)
                SettingRow(label: "Preview:") {
                    if now.isEnabled {
                        HStack(spacing: 6) {
                            AgentIcon(icon: now.icon)
                            Text(verbatim: now.name.isEmpty ? "Agent" : now.name)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("integration.preview")
                        if let icon = now.icon, AgentSymbols.byIcon[icon] == nil {
                            SettingHelp(
                                "Browsers show the icon you choose. macOS has none like it, so "
                                    + "this app shows its own.")
                        }
                    } else {
                        SettingHelp(AgentIntegration.hidden)
                    }
                }
                SettingRow(label: "Your agent:") {
                    TimelineView(.periodic(from: .now, by: 60)) {
                        SettingHelp(model.heard(now: $0.date))
                    }
                    Button("Show Connect Steps", action: pane.showConnectSteps)
                        .accessibilityIdentifier("integration.connect")
                }
                if let problem = model.problem { FailureView(words: problem) }
            }
            .formStyle(.columns)
        } else if let problem = model.problem {
            FailureView(words: problem)
        } else {
            ProgressView().controlSize(.small).accessibilityLabel("Loading agent settings")
        }
    }

    @ViewBuilder private func settings(_ now: AgentIntegration) -> some View {
        SettingRow(label: "Agent tools:", help: AgentIntegration.enabledHelp) {
            SettingSwitch(
                title: "Show agent tools", id: "integration.enabled", value: now.isEnabled
            ) { try await model.apply(.enabled($0)) }
        }
        SettingRow(label: "Custom name:", help: AgentIntegration.nameHelp) {
            SettingField(
                label: "Custom name", id: "integration.name", value: now.name, prompt: "Agent",
                width: 220
            ) { try await model.apply(.name($0)) }
        }
        SettingRow(label: "Icon:", help: AgentIntegration.iconHelp) {
            IconSetting(icon: now.icon) { try await model.apply(.icon($0)) }
        }
        SettingRow(label: "Queue:", help: AgentIntegration.expiryHelp) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Unanswered items expire after").accessibilityHidden(true)
                SettingField(
                    label: "Unanswered items expire after, days", id: "integration.expiry",
                    value: String(now.expireDays), width: 52, unit: "days"
                ) { try await model.apply(.expireDays($0)) }
            }
        }
    }
}

/// A checkbox that applies at once.
struct SettingSwitch: View {
    let title: String
    let id: String
    let value: Bool
    let apply: (Bool) async throws -> Void
    @State private var chosen: Bool?
    @State private var write = SettingWrite()

    var body: some View {
        Toggle(
            title,
            isOn: Binding {
                chosen ?? value
            } set: { new in
                chosen = new
                write.send {
                    defer { if chosen == new { chosen = nil } }
                    try await apply(new)
                }
            }
        )
        .accessibilityIdentifier(id)
        if let problem = write.problem { ProblemText(problem) }
    }
}

/// The robot, or a Material Symbol by its name.
private struct IconSetting: View {
    let icon: String?
    let apply: (String?) async throws -> Void
    /// The person chose a Material icon and has not named it yet.
    @State private var isNaming = false
    @State private var write = SettingWrite()

    private var isMaterial: Bool { isNaming || icon != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(
                "Agent icon",
                selection: Binding {
                    isMaterial
                } set: {
                    choose($0)
                }
            ) {
                Text("Purser robot (default)").tag(false)
                Text("Material icon").tag(true)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            .accessibilityIdentifier("integration.icon")
            if isMaterial {
                HStack(alignment: .firstTextBaseline) {
                    SettingField(
                        label: "Material icon name", id: "integration.icon.name",
                        value: icon ?? "", prompt: "smart_toy", width: 160
                    ) { try await apply($0) }
                    Menu("Suggestions") {
                        ForEach(AgentIntegration.suggestions, id: \.self) { name in
                            Button(name) { write.send { try await apply(name) } }
                        }
                    }
                    .fixedSize()
                    .accessibilityIdentifier("integration.icon.suggestions")
                }
                .padding(.leading, 20)
            }
            if let problem = write.problem { ProblemText(problem) }
        }
        .onChange(of: icon) { isNaming = false }
    }

    private func choose(_ material: Bool) {
        isNaming = material
        if !material, icon != nil { write.send { try await apply(nil) } }
    }
}
