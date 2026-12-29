import AppKit
import PurserKit
import SwiftUI

/// The first items of Needs attention with their buttons, on the Overview: the page's own list, as
/// tall as its rows. The open item shows its comparison and its buttons, and Return runs its
/// default one.
@MainActor final class OverviewAttention {
    let decisions: AttentionDecisions
    let list = AttentionList(isFitted: true)
    let state = OverviewAttentionState()
    private var following: Task<Void, Never>?

    private var model: AttentionModel { decisions.model }

    /// Nil without a server. Sheets open on `page`.
    init?(context: PageContext, page: NSViewController) {
        guard let model = AttentionModel(session: context.session, limit: AttentionPreview.shown)
        else { return nil }
        decisions = AttentionDecisions(model, context: context, page: page)
        list.onOpen = { [weak self] in
            self?.model.open($0)
            self?.update()
        }
        list.onFit = { [state] in state.height = $0 }
        decisions.serve(list)
        follow()
    }

    isolated deinit { following?.cancel() }

    private struct Clock: Equatable, Sendable {
        let zone: TimeZone
        let today: LedgerDay?
        let canWrite: Bool?
    }

    private func follow() {
        following = Task { [weak self, model, session = decisions.session] in
            let changes = Observations {
                // What the lines are made of; `update` reads it again.
                _ = (model.groups, model.openID, model.leavesOut)
                return Clock(
                    zone: session.values.timeZone, today: session.today,
                    canWrite: session.person?.canWrite)
            }
            var before: Clock?
            for await now in changes {
                guard let self else { return }
                if let before, before != now { model.rebuild() }
                before = now
                update()
            }
        }
    }

    private func update() {
        list.values = decisions.session.values
        list.actions = decisions.makeActions()
        list.show(decisions.lines)
        state.leavesOut = model.leavesOut
    }

    func resume() { model.resume() }

    /// `isLeft` when another page took the Overview's place: what was decided is no longer shown.
    func pause(isLeft: Bool) {
        model.pause()
        if isLeft { model.forgetDecisions() }
    }
}

/// What the group draws around the list.
@MainActor @Observable final class OverviewAttentionState {
    var height: CGFloat = 0
    /// Something waits that is not among the items.
    var leavesOut = false
}

/// The list among the group's SwiftUI views.
struct OverviewAttentionList: View {
    let attention: OverviewAttention

    var body: some View {
        Host(list: attention.list)
            .frame(height: attention.state.height)
            // Its words line up with the group's heading, and its selection reaches past them.
            .padding(.horizontal, -16)
    }

    private struct Host: NSViewControllerRepresentable {
        let list: AttentionList

        func makeNSViewController(context: Context) -> AttentionList { list }
        func updateNSViewController(_ list: AttentionList, context: Context) {}
    }
}
