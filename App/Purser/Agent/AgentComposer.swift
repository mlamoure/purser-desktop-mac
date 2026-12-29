import AppKit
import PurserKit
import SwiftUI

/// Whether the agent is asked or changes something.
struct AgentModePicker: View {
    let label: String
    @Binding var mode: AgentMode

    var body: some View {
        AgentSegments(
            label: label, identifier: "agent.mode",
            choices: [(.question, "Ask"), (.change, "Have It Change Something")], choice: $mode)
    }
}

/// Segments in the agent's colour. SwiftUI's have the app's, and are all as wide as the widest,
/// which is more than the pane has at its narrowest.
struct AgentSegments<Choice: Hashable>: NSViewRepresentable {
    let label: String
    let identifier: String
    let choices: [(Choice, String)]
    @Binding var choice: Choice

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: choices.map(\.1), trackingMode: .selectOne,
            target: context.coordinator, action: #selector(Coordinator.chosen))
        control.segmentDistribution = .fit
        control.selectedSegmentBezelColor = .systemIndigo
        control.setAccessibilityLabel(label)
        control.setAccessibilityIdentifier(identifier)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.choose = { choice = choices[$0].0 }
        control.selectedSegment = choices.firstIndex { $0.0 == choice } ?? -1
        control.isEnabled = context.environment.isEnabled
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context
    ) -> CGSize? { nsView.intrinsicContentSize }

    @MainActor final class Coordinator: NSObject {
        var choose: (Int) -> Void = { _ in }

        @objc func chosen(_ control: NSSegmentedControl) { choose(control.selectedSegment) }
    }
}

/// An item of a question, or the request a follow-up belongs to.
struct AgentChip: View {
    let label: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(label).lineLimit(1).truncationMode(.middle)
            Button("Remove \(label)", systemImage: "xmark", action: remove)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .imageScale(.small)
                .help("Remove")
        }
        .font(.subheadline)
        .foregroundStyle(.readableIndigo)
        .padding(.leading, 7)
        .padding(.trailing, 5)
        .padding(.vertical, 2)
        .background(Color.agent.opacity(0.12), in: .rect(cornerRadius: 5))
        .help(label)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("agent.chip")
    }
}

struct AgentItemChips: View {
    let store: AgentStore
    let draft: AgentDraft

    var body: some View {
        FlowLayout(spacing: 5, lineSpacing: 5) {
            ForEach(draft.items, id: \.self) { item in
                AgentChip(label: store.words(for: item)) { draft.remove(item) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Items")
    }
}

/// Questions to start from. One fills in the text and is never sent by itself.
struct AgentStartingQuestions: View {
    let store: AgentStore
    let draft: AgentDraft
    let focus: TextFocus

    var body: some View {
        let questions = store.suggestions(draft.mode ?? .question, for: draft.items)
        if !questions.isEmpty {
            FlowLayout(spacing: 5, lineSpacing: 5) {
                ForEach(questions, id: \.self) { question in
                    AgentFillButton(question) {
                        draft.fill(question)
                        focus.take()
                    }
                    .font(.subheadline)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Starting questions")
        }
    }
}

/// How much of the text is left, once it matters.
struct AgentLength: View {
    let draft: AgentDraft

    var body: some View {
        if draft.length > AgentLimits.text - 400 {
            Text("\(draft.length.formatted()) of \(AgentLimits.text.formatted()) characters")
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(draft.length > AgentLimits.text ? .readableRed : .readableQuiet)
        }
    }
}

/// New Thread: a question about what the page shows, written in the pane.
struct AgentNewThreadView: View {
    let model: AgentPaneModel

    var body: some View {
        if let draft = model.newDraft {
            @Bindable var draft = draft
            let mode = draft.mode ?? .question
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if draft.items.isEmpty {
                        Text("Select a row or open a page, then choose New Thread.")
                            .foregroundStyle(.readableQuiet)
                    }
                    AgentStartingQuestions(
                        store: model.store, draft: draft, focus: model.composerFocus)
                    Text(AgentWords.explanation(mode, model.store.name))
                        .font(.subheadline)
                        .foregroundStyle(.readableQuiet)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            Divider()
            AgentFoot(
                model: model, draft: draft, mode: mode, label: "Your message", placeholder: "",
                action: AgentWords.send(mode, model.store.name)
            ) {
                AgentItemChips(store: model.store, draft: draft)
            }
        }
    }
}

/// A follow-up. Its chip is the request it belongs to; without it, it is a new thread.
struct AgentFollowUpView: View {
    let model: AgentPaneModel
    let thread: AgentThread

    var body: some View {
        let draft = model.followUp(to: thread.id)
        AgentFoot(
            model: model, draft: draft, mode: draft.mode ?? thread.followUpMode,
            label: "Ask a follow-up", placeholder: "Ask a follow-up…", action: "Send"
        ) {
            if let item = thread.items.first {
                let more = thread.items.count - 1
                let label = model.store.words(for: item) + (more > 0 ? " and \(more) more" : "")
                AgentChip(label: label) { model.newThread() }
            }
        }
    }
}

/// The composer at the pane's foot.
private struct AgentFoot<Chips: View>: View {
    let model: AgentPaneModel
    let draft: AgentDraft
    let mode: AgentMode
    let label: String
    let placeholder: String
    let action: String
    @ViewBuilder let chips: Chips

    var body: some View {
        @Bindable var draft = draft
        VStack(alignment: .leading, spacing: 8) {
            chips
            AgentModePicker(
                label: "Request mode",
                mode: Binding {
                    mode
                } set: {
                    draft.mode = $0
                })
            AgentTextView(
                text: $draft.text, label: label, placeholder: placeholder,
                identifier: "agent.composer", focus: model.composerFocus,
                send: { model.send(draft, mode) }, cancel: model.leave
            )
            .frame(height: 62)
            if let problem = draft.problem { FailureView(words: problem) }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    AgentLength(draft: draft)
                    if model.store.summary?.agent.presence == .disconnected {
                        Text(AgentWords.waits).font(.subheadline).foregroundStyle(.readableQuiet)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(draft.isSending ? "Sending…" : action) { model.send(draft, mode) }
                    .buttonStyle(.borderedProminent)
                    .help("Send (⌘Return)")
                    .disabled(!draft.canSend)
                    .accessibilityIdentifier("agent.send")
            }
        }
        .disabled(draft.isSending)
        .padding(12)
    }
}
