import PurserKit
import SwiftUI

/// The settings of the Security pane: encryption, single sign-on, how long a sign-in lasts, and how
/// Purser is reached.
struct SecurityForm: View {
    let pane: SecurityPane

    @Environment(\.values) private var values

    private var model: SecurityModel { pane.model }

    var body: some View {
        Form {
            if let settings = model.settings {
                encryption(settings.encryption)
                Divider()
                signOn(settings.signOn)
                Divider()
                limits(settings)
                Divider()
            } else if let problem = model.problem {
                failure(problem)
            }
            if let reach = model.reach {
                ReachRows(
                    reach: reach, advice: model.advice ?? [], connection: model.connection)
            } else if model.settings != nil, let problem = model.reachProblem {
                failure(problem)
            }
        }
        .formStyle(.columns)
    }

    private func failure(_ words: ErrorWords) -> some View {
        ReadFailure(words: words) {
            model.stop()
            model.start()
        }
    }

    @ViewBuilder private func limits(_ settings: SecuritySettings) -> some View {
        ForEach(SessionLimit.allCases) { limit in
            SettingRow(label: "\(limit.label):") {
                SettingField(
                    label: "\(limit.label), \(limit.unit)", id: "security.\(limit.rawValue)",
                    value: String(settings[limit]), width: 60, unit: limit.unit
                ) { try await pane.set(limit, typed: $0) }
            }
        }
        SettingRow(label: "") {
            SettingHelp(SessionLimit.help)
            Button("Signed-In Devices") { SettingsRegistry.open("devices", nil) }
                .buttonStyle(.link)
                .font(.subheadline)
        }
    }

    @ViewBuilder private func encryption(_ state: EncryptionState) -> some View {
        SettingRow(label: "Encryption:") {
            VStack(alignment: .leading, spacing: 6) {
                Label(
                    state.status,
                    systemImage: state.isOn
                        ? "checkmark.circle.fill" : "exclamationmark.octagon.fill"
                )
                .foregroundStyle(state.isOn ? Color.primary : Color(nsColor: .readableRed))
                .accessibilityIdentifier("security.encryption")
                SettingHelp(state.explanation)
                SettingHelp(state.savedLine(values)).accessibilityIdentifier("security.key.saved")
                if state.keySaved == nil {
                    Button("Record Your Key…", action: pane.recordKey)
                        .accessibilityIdentifier("security.key.record")
                }
                FoldOut("Technical Detail") {
                    VStack(alignment: .leading, spacing: 6) {
                        SettingHelp(state.check)
                        if !state.scopes.isEmpty {
                            SettingHelp("Encrypted in the database:")
                            ForEach(state.scopes, id: \.self) { scope in
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text("•").font(.subheadline).accessibilityHidden(true)
                                    SettingHelp(scope)
                                }
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier("security.scope")
                            }
                        }
                        SettingHelp(EncryptionState.readable)
                    }
                    .padding(.top, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(width: 500)
            }
        }
    }

    @ViewBuilder private func signOn(_ settings: SignOnSettings) -> some View {
        SettingRow(label: "Single sign-on:") {
            VStack(alignment: .leading, spacing: 6) {
                Text(
                    verbatim: [settings.status, settings.issuer].compactMap(\.self)
                        .joined(separator: " · ")
                )
                .textSelection(.enabled)
                .accessibilityIdentifier("security.signon")
                SettingHelp(SignOnSettings.help)
                if let reach = model.reach {
                    AddressLine(
                        label: "Redirect URI",
                        address: SignOnSettings.redirectAddress(reach.publicURL),
                        id: "security.redirect.copy")
                }
                Button("Change…", action: pane.changeSignOn)
                    .accessibilityLabel("Change Single Sign-On…")
                    .accessibilityIdentifier("security.signon.change")
            }
        }
    }
}

/// How the server is reached, what this app connects to, and what to change on the server's side.
private struct ReachRows: View {
    let reach: NetworkReach
    let advice: [NetworkReach.Advice]
    let connection: (address: String, trust: String)?

    var body: some View {
        SettingRow(label: "How Purser is reached:") {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: reach.mode)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 500, alignment: .leading)
                    .accessibilityIdentifier("security.reach")
                if let connection {
                    SettingHelp(
                        "This app connects to \(connection.address). It trusts \(connection.trust)."
                    )
                }
                AddressLine(
                    label: "Agents connect at", address: reach.agentURL,
                    id: "security.agent-url.copy")
                ForEach(advice, id: \.self) { AdviceView(advice: $0) }
            }
        }
        if reach.guide != nil || reach.proxyGuide != nil {
            SettingRow(label: "To change this:") {
                VStack(alignment: .leading, spacing: 4) {
                    SettingHelp("It is set where Purser is installed, not here.")
                    if let guide = reach.guide {
                        Link("Reach Purser from Other Machines", destination: guide)
                    }
                    if let guide = reach.proxyGuide {
                        Link("Put Purser Behind a Reverse Proxy", destination: guide)
                    }
                }
            }
        }
    }
}

/// A piece of advice, with the lines it asks for to copy.
struct AdviceView: View {
    let advice: NetworkReach.Advice

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if advice.isWarning {
                Label {
                    SettingHelp(advice.sentence)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(
                        .readableOrange
                    )
                    .accessibilityLabel("Warning")
                }
            } else {
                SettingHelp(advice.sentence)
            }
            if let lines = advice.lines {
                HStack(alignment: .top) {
                    Text(verbatim: lines)
                        .font(.subheadline.monospaced())
                        .textSelection(.enabled)
                        .padding(8)
                        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 6))
                    CopyButton(
                        title: lines.contains("\n") ? "Copy Lines" : "Copy Line",
                        id: "reach.lines.copy"
                    ) { lines }
                    .controlSize(.small)
                }
            }
        }
    }
}

/// An address with what it is for, to select or copy.
private struct AddressLine: View {
    let label: String
    let address: String
    let id: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(verbatim: "\(label): \(address)")
                .font(.subheadline)
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
            CopyButton(title: "Copy", id: id) { address }
                .controlSize(.small)
                .accessibilityLabel(Text(verbatim: "Copy \(label)"))
        }
        .frame(maxWidth: 500, alignment: .leading)
    }
}

/// A disclosure whose words open it too, not its triangle alone.
struct FoldOut<Content: View>: View {
    private let title: String
    private let content: Content
    @State private var isOpen = false

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        DisclosureGroup(isExpanded: $isOpen) {
            content
        } label: {
            Text(title).contentShape(.rect).onTapGesture { isOpen.toggle() }
        }
    }
}
