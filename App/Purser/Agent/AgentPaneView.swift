import PurserKit
import SwiftUI

extension Color {
    /// The agent's own controls have it, and nothing else in the app.
    static let agent = Color(nsColor: .systemIndigo)
}

/// The pane: who the agent is, what is under way, and a request or the list of them.
struct AgentPaneView: View {
    let model: AgentPaneModel

    private var store: AgentStore { model.store }

    var body: some View {
        VStack(spacing: 0) {
            AgentHeading(model: model)
            Divider()
            AgentCards(model: model)
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .tint(.agent)
        .environment(\.values, model.session.values)
        .onChange(of: store.neverConnected, initial: true) { _, never in
            // The steps stay after the agent connected, to say that it did.
            if never { model.showConnectSteps() }
        }
    }

    @ViewBuilder private var content: some View {
        if store.summary == nil {
            AgentNote("Loading…")
        } else {
            switch model.screen {
            case .connect: AgentConnectView(model: model)
            case .requests: AgentRequestsView(model: model)
            case .newThread: AgentNewThreadView(model: model)
            case .thread:
                if let conversation = model.conversation {
                    AgentThreadView(model: model, conversation: conversation).id(conversation.id)
                }
            }
        }
    }
}

/// A quiet sentence where there is nothing else.
struct AgentNote: View {
    private let sentence: String

    init(_ sentence: String) { self.sentence = sentence }

    var body: some View {
        Text(sentence)
            .foregroundStyle(.readableQuiet)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
    }
}

private struct AgentHeading: View {
    let model: AgentPaneModel
    @Environment(\.values) private var values

    private var store: AgentStore { model.store }

    var body: some View {
        HStack(spacing: 8) {
            if isInside {
                Button("Requests", systemImage: "chevron.backward") { model.showRequests() }
                    .help("Requests")
                    .accessibilityIdentifier("agent.back")
            }
            AgentIcon(icon: store.summary?.agent.icon)
            VStack(alignment: .leading, spacing: 1) {
                Text(store.neverConnected ? "Agent" : store.name)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let words = presence {
                    Text(words)
                        .font(.subheadline)
                        .foregroundStyle(.readableQuiet)
                        .lineLimit(2)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("agent.heading")
            Spacer(minLength: 0)
            if store.canAsk, model.screen != .newThread {
                Button("New Thread", systemImage: "square.and.pencil") { model.newThread() }
                    .help("New Thread")
                    .accessibilityIdentifier("agent.new")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var isInside: Bool {
        switch model.screen {
        case .requests: false
        case .connect: store.canAsk
        case .newThread, .thread: true
        }
    }

    private var presence: String? {
        guard let summary = store.summary, !store.neverConnected else { return nil }
        if summary.working > 0 { return "Working" }
        return summary.agent.presenceWords(values, now: .now)
    }
}

/// The agent's sign: the icon chosen for it, as far as macOS has it.
struct AgentIcon: View {
    /// The icon's name on the server.
    let icon: String?
    var size: CGFloat = 24

    var body: some View {
        Image(systemName: AgentSymbols.symbol(for: icon))
            .font(.system(size: size * 0.55, weight: .medium))
            .foregroundStyle(Color.agent)
            .frame(width: size, height: size)
            .background(Color.agent.opacity(0.14), in: .rect(cornerRadius: size * 0.25))
            .accessibilityHidden(true)
    }
}

/// A link of the agent's: to a row it names, or to more of a request.
struct AgentLink: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title).foregroundStyle(.readableIndigo).multilineTextAlignment(.leading)
        }
        .buttonStyle(.link)
    }
}

/// Fills in words for the person to send. The whole sentence shows, on as many lines as it needs,
/// which a system button does not do.
struct AgentFillButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .foregroundStyle(.readableIndigo)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.agent.opacity(0.14), in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
