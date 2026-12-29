import PurserKit
import SwiftUI

/// One request: what was asked about which items, what the agent does, its answers, and a
/// follow-up at the foot.
struct AgentThreadView: View {
    let model: AgentPaneModel
    let conversation: AgentConversation
    @State private var isResending = false
    @State private var resendProblem: ErrorWords?

    var body: some View {
        if let thread = conversation.thread {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) { entries(of: thread) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .accessibilityIdentifier("agent.thread")
                if !thread.status.isClosed {
                    Divider()
                    AgentFollowUpView(model: model, thread: thread)
                }
            }
        } else if let problem = conversation.problem {
            FailureView(words: problem).padding(12)
        } else {
            AgentNote("Loading thread…")
        }
    }

    @ViewBuilder private func entries(of thread: AgentThread) -> some View {
        ForEach(thread.entries) { entry in
            switch entry.kind {
            case .person: AgentMessageView(model: model, entry: entry, items: thread.items)
            case .answer:
                AgentAnswerView(
                    model: model, entry: entry, changed: conversation.changed(by: entry),
                    suggest: thread.items.isEmpty || thread.status.isClosed
                        ? nil : { suggest($0, in: thread) })
            case .activity:
                AgentActivityLine(text: entry.text ?? "Activity unavailable", at: entry.at)
            }
        }
        if let pickedUp = thread.pickedUpAt { AgentActivityLine(text: "Picked up", at: pickedUp) }
        if thread.status == .queued { AgentQueuedLine(store: model.store) }
        if let problem = model.linkProblem { FailureView(words: problem) }
        if let problem = conversation.problem { FailureView(words: problem) }
        if let problem = conversation.seenProblem {
            FailureView(words: problem)
            AgentLink("Mark Answer Seen") { Task { await conversation.markSeenAgain() } }
        }
        if conversation.hasChangesToShow {
            Button("Show What Changed") { model.showChanges(conversation) }
                .accessibilityIdentifier("agent.changes")
        }
        if let closed = AgentWords.closed(thread.status) {
            Divider()
            Text(closed).foregroundStyle(.readableQuiet)
            Button(isResending ? "Resending…" : "Resend") { resend() }
                .disabled(isResending)
                .accessibilityIdentifier("agent.resend")
            if let resendProblem { FailureView(words: resendProblem) }
        }
    }

    private func suggest(_ change: String, in thread: AgentThread) {
        model.followUp(to: thread.id).suggest(change)
        model.composerFocus.take()
    }

    private func resend() {
        isResending = true
        resendProblem = nil
        Task {
            do {
                let new = try await model.store.resend(conversation.id)
                if model.conversation === conversation { model.show(thread: new.id) }
            } catch is CancellationError {
            } catch { resendProblem = ErrorWords(error) }
            isResending = false
        }
    }
}

private struct AgentQueuedLine: View {
    let store: AgentStore

    var body: some View {
        Text(
            store.summary?.agent.presence == .disconnected
                ? "Queued. \(AgentWords.queueExplained(expireDays: store.settings?.expireDays ?? 7))"
                : "Queued"
        )
        .font(.subheadline)
        .foregroundStyle(.readableQuiet)
        .accessibilityIdentifier("agent.queued")
    }
}

private struct AgentActivityLine: View {
    let text: String
    let at: Date
    @Environment(\.values) private var values

    var body: some View {
        Text("\(text) · \(values.time(at, now: .now))")
            .font(.subheadline)
            .foregroundStyle(.readableQuiet)
            .padding(.leading, 10)
            .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 2) }
            .accessibilityElement(children: .combine)
    }
}

private struct AgentMessageView: View {
    let model: AgentPaneModel
    let entry: AgentEntry
    let items: [AgentAnchor]
    @Environment(\.values) private var values

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items, id: \.self) { item in
                AgentLink("About · \(model.store.words(for: item))") { model.follow(item) }
                    .font(.subheadline)
            }
            Text(entry.text ?? "Message unavailable").textSelection(.enabled)
            Text(
                "\(entry.authorName ?? "Purser user") · \(AgentWords.kind(entry.mode)) · "
                    + values.time(entry.at, now: .now)
            )
            .font(.subheadline)
            .foregroundStyle(.readableQuiet)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
        .padding(.leading, 16)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Person message")
    }
}

private struct AgentAnswerView: View {
    let model: AgentPaneModel
    let entry: AgentEntry
    let changed: Int?
    /// Nil where the thread takes no follow-up.
    let suggest: ((String) -> Void)?
    @Environment(\.values) private var values

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if entry.couldNot { Text(AgentWords.couldNot(name)).fontWeight(.medium) }
            if let text = entry.text {
                AgentAnswerText(text: text)
            } else {
                Text("Answer unavailable")
            }
            ForEach(Array(entry.references.enumerated()), id: \.offset) { _, reference in
                AgentLink(model.store.words(for: reference)) { model.follow(reference) }
                    .accessibilityIdentifier("agent.reference")
            }
            Text(details).font(.subheadline).foregroundStyle(.readableQuiet)
            if let change = entry.suggestedChange, let suggest {
                AgentFillButton("Have \(name) \(change)") { suggest(change) }
                    .accessibilityIdentifier("agent.suggestion")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agent answer")
    }

    private var name: String { model.store.name }

    private var details: String {
        [name, values.time(entry.at, now: .now), AgentWords.changed(changed)]
            .compactMap(\.self).joined(separator: " · ")
    }
}

/// An answer's formatting as native text. It is somebody else's text: nothing in it is loaded or
/// followed.
struct AgentAnswerText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(AgentText(text).blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let spans): Text(Self.styled(spans))
                case .list(let isNumbered, let items):
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(isNumbered ? "\(index + 1)." : "•").monospacedDigit()
                                    .accessibilityHidden(!isNumbered)
                                Text(Self.styled(item))
                            }
                            .readAsOneText()
                        }
                    }
                case .code(let code):
                    Text(code)
                        .font(.system(.callout, design: .monospaced))
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 6))
                }
            }
        }
        .textSelection(.enabled)
    }

    static func styled(_ spans: [AgentText.Span]) -> AttributedString {
        spans.reduce(into: AttributedString()) { text, span in
            var part = AttributedString(span.text)
            var intent: InlinePresentationIntent = []
            if span.isStrong { intent.insert(.stronglyEmphasized) }
            if span.isEmphasized { intent.insert(.emphasized) }
            if span.isCode { intent.insert(.code) }
            if !intent.isEmpty { part.inlinePresentationIntent = intent }
            text += part
        }
    }
}
