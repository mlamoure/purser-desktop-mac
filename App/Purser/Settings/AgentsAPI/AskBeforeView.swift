import PurserKit
import SwiftUI

/// Agents & API › Ask Me Before: whether an agent's app asks the person before four changes.
struct AskBeforeView: View {
    let session: AppSession
    let settings: ServerSettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let now = settings.settings {
                LabeledContent("Ask me before these changes:") {
                    SettingPicker(
                        label: "Ask me before these changes", id: "agents.ask-before",
                        value: now.askBefore,
                        choices: AskBefore.choices.map {
                            ($0, session.values.choice(.askBefore, $0))
                        }
                    ) { try await settings.apply(.askBefore($0)) }
                }
                .fixedSize()
            } else if let problem = settings.problem {
                FailureView(words: problem)
            }
            Text(AskBefore.what).fixedSize(horizontal: false, vertical: true)
            Text(AskBefore.isOff).fixedSize(horizontal: false, vertical: true)
            DisclosureGroup("It needs an agent app that can ask") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(AskBefore.details, id: \.self) {
                        Text(verbatim: $0)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
            }
            .accessibilityIdentifier("agents.ask-before.more")
        }
        .frame(maxWidth: 640, alignment: .leading)
    }
}
