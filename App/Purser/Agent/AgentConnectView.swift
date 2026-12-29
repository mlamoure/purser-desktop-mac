import AppKit
import PurserKit
import SwiftUI

/// How the person's own agent gets here: a token, what to tell it, and whether it arrived.
struct AgentConnectView: View {
    private enum Way: Hashable { case instructions, skill }

    let model: AgentPaneModel
    @State private var way = Way.instructions
    @State private var hasCopied = false

    private static let skill = URL(
        string: "https://mlamoure.github.io/purser/how-to/agent-skills/")!

    private var store: AgentStore { model.store }
    private var isAdministrator: Bool { model.session.person?.isAdministrator == true }
    private var isConnected: Bool { store.summary?.agent.presence == .connected }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(AgentWords.connect).font(.headline).accessibilityAddTraits(.isHeader)
                    Text(
                        "Connect the agent you already use to answer your questions and requests "
                            + "here."
                    )
                    .foregroundStyle(.readableQuiet)
                }
                if !store.isEnabled {
                    Text("The agent tools are hidden for everyone. Settings brings them back.")
                }
                step(1, "Give your agent access") { access }
                step(2, "Tell your agent how to connect to the Purser UI") { instructions }
                step(3, isConnected ? "Connected" : "Waiting for your agent…") { EmptyView() }
                    .accessibilityIdentifier("agent.waiting")
                foot
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .accessibilityIdentifier("agent.connect")
    }

    private func step(
        _ number: Int, _ title: String, @ViewBuilder content: () -> some View
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(
                systemName: number == 3 && isConnected
                    ? "checkmark.circle.fill" : "\(number).circle"
            )
            .foregroundStyle(Color.agent)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).fontWeight(.medium)
                content()
            }
        }
    }

    @ViewBuilder private var access: some View {
        Text("A token decides what it can read and change.")
            .font(.subheadline)
            .foregroundStyle(.readableQuiet)
        if isAdministrator {
            Button("Create a Token…") { model.open(.settings("agents"), false) }
        } else {
            Text(AgentWords.askAdministrator).font(.subheadline).foregroundStyle(.readableQuiet)
        }
    }

    @ViewBuilder private var instructions: some View {
        AgentSegments(
            label: "Connect instructions", identifier: "agent.way",
            choices: [(.instructions, "Instructions"), (.skill, "Skill")], choice: $way)
        switch way {
        case .instructions:
            if let address = store.settings?.publicURL {
                let text = AgentWords.instructions(publicURL: address).text
                Text(text)
                    .font(.subheadline)
                    .textSelection(.enabled)
                    .padding(8)
                    .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 6))
                Button(hasCopied ? "Copied" : "Copy Instructions") { copy(text) }
                    .accessibilityIdentifier("agent.copy")
            }
        case .skill:
            Text(
                "Agents that read skills over MCP get purser-ui from Purser automatically. Others "
                    + "can install it from the docs."
            )
            .font(.subheadline)
            .foregroundStyle(.readableQuiet)
            Link("Open the Docs", destination: Self.skill)
        }
    }

    @ViewBuilder private var foot: some View {
        HStack {
            if isAdministrator, store.isEnabled {
                Button("Hide the Agent Tools…") { model.confirmHiding() }
                    .accessibilityIdentifier("agent.hide")
            }
            Spacer()
            if store.canAsk {
                Button("Done") { model.showRequests() }.accessibilityIdentifier("agent.done")
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        hasCopied = true
        AccessibilityNotification.Announcement("Copied").post()
        Task {
            try? await Task.sleep(for: .seconds(2))
            hasCopied = false
        }
    }
}
