import PurserKit
import SwiftUI

/// The requests: open ones first, then the newest.
struct AgentRequestsView: View {
    let model: AgentPaneModel
    @State private var selected: String?
    @FocusState private var hasFocus: Bool

    private var store: AgentStore { model.store }

    var body: some View {
        VStack(spacing: 0) {
            AgentAwayView(model: model)
            list
        }
        .onChange(of: model.listFocus, initial: true) { _, count in
            guard count > 0 else { return }
            hasFocus = true
            selected = selected ?? store.threads.first?.id
        }
    }

    @ViewBuilder private var list: some View {
        if !store.hasReadThreads {
            if let problem = store.threadsProblem {
                FailureView(words: problem).padding(12)
            } else {
                AgentNote("Loading threads…")
            }
        } else if store.threads.isEmpty {
            AgentNote("No agent requests yet.")
        } else {
            List(selection: $selected) {
                Section("Recent Threads") {
                    ForEach(store.threads) { item in
                        AgentRequestRow(item: item)
                            .contentShape(.rect)
                            .simultaneousGesture(
                                TapGesture().onEnded { model.show(thread: item.id) }
                            )
                            .tag(item.id)
                    }
                }
                if let problem = store.threadsProblem { FailureView(words: problem) }
                if store.hasOlderThreads {
                    AgentLink(store.isReadingOlder ? "Loading…" : "Show Older Threads") {
                        Task { await store.readOlderThreads() }
                    }
                    .disabled(store.isReadingOlder)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .focused($hasFocus)
            .onKeyPress(.return) {
                guard let selected else { return .ignored }
                model.show(thread: selected)
                return .handled
            }
            .onKeyPress(.escape) {
                model.leave()
                return .handled
            }
            .accessibilityIdentifier("agent.requests")
        }
    }
}

private struct AgentRequestRow: View {
    let item: AgentThreadItem
    @Environment(\.values) private var values

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.preview ?? "Message unavailable")
                .fontWeight(item.hasNewAnswer ? .semibold : .regular)
                .lineLimit(2)
            HStack(spacing: 6) {
                if item.hasNewAnswer {
                    Text("New answer")
                        .fontWeight(.semibold)
                        .foregroundStyle(.readableIndigo)
                }
                Text(words).foregroundStyle(.readableQuiet)
            }
            .font(.subheadline)
            .lineLimit(1)
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var words: String {
        let status = values.choice(.requestStatus, item.status.code)
        let time = values.time(item.createdAt, now: .now)
        return "\(status) · \(AgentWords.kind(item.mode)) · \(time)"
    }
}

/// What waits for the agent, and what asking does while it is away. Nothing while it is connected
/// and has everything.
struct AgentAwayView: View {
    let model: AgentPaneModel
    @Environment(\.values) private var values

    var body: some View {
        let store = model.store
        if let summary = store.summary, summary.queued > 0 || isAway {
            VStack(alignment: .leading, spacing: 6) {
                if isAway {
                    Text("\(store.name) isn’t connected right now.").fontWeight(.medium)
                    Text(
                        summary.agent.awayWords(
                            expireDays: store.settings?.expireDays ?? 7, values, now: .now)
                    )
                    .font(.subheadline)
                    .foregroundStyle(.readableQuiet)
                    AgentLink("Show the Connect Steps") { model.showConnectSteps() }
                        .font(.subheadline)
                        .accessibilityIdentifier("agent.steps")
                }
                if summary.queued > 0 {
                    HStack {
                        Label(AgentWords.queued(summary.queued), systemImage: "tray")
                            .accessibilityIdentifier("agent.queue")
                        Spacer()
                        Button("Clear Queue…") { model.confirmClearing() }
                            .controlSize(.small)
                            .accessibilityIdentifier("agent.clear")
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            Divider()
        }
    }

    private var isAway: Bool { model.store.summary?.agent.presence == .disconnected }
}
