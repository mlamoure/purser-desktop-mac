import PurserKit
import SwiftUI

/// Ask, or have the agent change something: the popover on a row or on the toolbar's button.
struct AgentAskView: View {
    static let width: CGFloat = 400

    let model: AgentPaneModel
    let draft: AgentDraft
    let focus: TextFocus
    let send: () -> Void
    let cancel: () -> Void
    let showRequests: () -> Void

    private var store: AgentStore { model.store }

    var body: some View {
        @Bindable var draft = draft
        let mode = draft.mode ?? .question
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                AgentIcon(icon: store.summary?.agent.icon, size: 20)
                Text(AgentWords.title(mode, store.name))
                    .font(.headline)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let unseen = store.summary?.unseen, unseen > 0 {
                    AgentLink(unseen == 1 ? "1 New Answer" : "\(unseen) New Answers") {
                        showRequests()
                    }
                    .font(.subheadline)
                }
            }
            if draft.items.isEmpty {
                Text("Nothing is selected. Close this, select a row and ask again.")
                    .font(.subheadline)
                    .foregroundStyle(.readableQuiet)
            } else {
                AgentItemChips(store: store, draft: draft)
            }
            AgentModePicker(
                label: "Request mode",
                mode: Binding {
                    mode
                } set: {
                    draft.mode = $0
                })
            AgentStartingQuestions(store: store, draft: draft, focus: focus)
            AgentTextView(
                text: $draft.text, label: "Your message",
                hint: AgentWords.explanation(mode, store.name), identifier: "ask.text",
                focus: focus, send: send, cancel: cancel
            )
            .frame(height: 72)
            VStack(alignment: .leading, spacing: 3) {
                AgentLength(draft: draft)
                Text(AgentWords.explanation(mode, store.name)).foregroundStyle(.readableQuiet)
                if store.summary?.agent.presence == .disconnected {
                    Text(AgentWords.waits).fontWeight(.medium)
                }
            }
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
            if let problem = draft.problem { FailureView(words: problem) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(draft.isSending ? "Sending…" : AgentWords.send(mode, store.name)) { send() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .help("Send (⌘Return)")
                    .disabled(!draft.canSend)
                    .accessibilityIdentifier("ask.send")
            }
        }
        .padding(14)
        .frame(width: Self.width)
        .tint(.agent)
        .environment(\.values, model.session.values)
    }
}
