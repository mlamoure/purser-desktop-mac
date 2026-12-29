import PurserKit
import SwiftUI

/// The changes the person waits for: a card while the agent works on one, and one with its result
/// until it is dismissed.
struct AgentCards: View {
    let model: AgentPaneModel

    var body: some View {
        let follows = model.store.follows.filter { $0.work != nil || !$0.results.isEmpty }
        if !follows.isEmpty {
            ViewThatFits(in: .vertical) {
                cards(follows)
                ScrollView { cards(follows) }
            }
            .frame(maxHeight: 260)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func cards(_ follows: [AgentFollow]) -> some View {
        VStack(spacing: 8) {
            ForEach(follows) { follow in
                if let work = follow.work {
                    AgentWorkCard(model: model, id: follow.id, work: work)
                }
                ForEach(follow.results) { result in
                    AgentResultCard(model: model, follow: follow, result: result)
                }
            }
        }
        .padding([.horizontal, .top], 12)
        .padding(.bottom, 8)
    }
}

extension View {
    fileprivate func card(_ label: String) -> some View {
        fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.agent.opacity(0.08), in: .rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.agent.opacity(0.35)) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
    }
}

extension AgentPaneModel {
    fileprivate func isShowing(_ thread: String) -> Bool { screen == .thread(thread) }
}

private struct AgentWorkCard: View {
    let model: AgentPaneModel
    let id: String
    let work: AgentFollow.Work

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            ProgressView().controlSize(.small).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Working on your request: \(Text(work.firstLine).fontWeight(.semibold))")
                    .lineLimit(3)
                if let words = AgentWords.working(changed: work.changed) {
                    Text(words).font(.subheadline).foregroundStyle(.readableQuiet)
                }
                if !model.isShowing(id) {
                    AgentLink("Open") { model.show(thread: id) }
                }
            }
        }
        .card("Working on your request")
        .accessibilityIdentifier("agent.working")
    }
}

private struct AgentResultCard: View {
    let model: AgentPaneModel
    let follow: AgentFollow
    let result: AgentFollow.Result

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(AgentWords.done(changed: result.changed)).fontWeight(.semibold)
                Spacer()
                Button("Dismiss", systemImage: "xmark") { model.store.dismiss(result) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Dismiss")
                    .accessibilityIdentifier("agent.dismiss")
            }
            if result.answer.couldNot {
                Text(AgentWords.couldNot(model.store.name)).foregroundStyle(.readableQuiet)
            }
            // The thread under the card has the answer already.
            if !model.isShowing(follow.id), let text = result.answer.text {
                AgentAnswerText(text: text)
            }
            if !model.isShowing(follow.id) {
                FlowLayout(spacing: 12, lineSpacing: 4) {
                    AgentLink("Show What Changed") { model.showChanges(follow.conversation) }
                    AgentLink("Open") { model.show(thread: follow.id) }
                    AgentLink("Ask a Follow-Up") {
                        model.show(thread: follow.id)
                        model.composerFocus.take()
                    }
                }
            }
        }
        .card("Request done")
        .accessibilityIdentifier("agent.result")
    }
}
