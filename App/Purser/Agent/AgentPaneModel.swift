import Foundation
import Observation
import PurserKit

/// What one window's pane shows, and the questions being written in that window.
@MainActor @Observable
final class AgentPaneModel {
    enum Screen: Equatable {
        case requests, newThread, connect
        case thread(String)
    }

    let session: AppSession
    private(set) var screen = Screen.requests
    private(set) var conversation: AgentConversation?
    /// The question under New Thread, and the page it is asked on.
    private(set) var newDraft: AgentDraft?
    private(set) var newRoute = Route.overview
    /// Why a link led nowhere.
    var linkProblem: ErrorWords?
    /// Counts up to put the keyboard in the list of requests.
    var listFocus = 0

    @ObservationIgnored let composerFocus = TextFocus()
    /// A page keeps its question while the person looks elsewhere.
    @ObservationIgnored private var drafts: [Route: AgentDraft] = [:]
    @ObservationIgnored private var followUps: [String: AgentDraft] = [:]

    // The pane's controller does these.
    @ObservationIgnored var open: (AgentDestination, _ toHistory: Bool) -> Void = { _, _ in }
    @ObservationIgnored var newThread: () -> Void = {}
    @ObservationIgnored var confirmClearing: () -> Void = {}
    @ObservationIgnored var confirmHiding: () -> Void = {}
    @ObservationIgnored var showChanges: (AgentConversation) -> Void = { _ in }
    /// Puts the keyboard back in the page.
    @ObservationIgnored var leave: () -> Void = {}

    @ObservationIgnored var isOnScreen = false {
        didSet { conversation?.isOnScreen = isOnScreen }
    }

    init(session: AppSession) { self.session = session }

    var store: AgentStore { session.agent }

    /// Another sign-in: nothing of the last one stays.
    func reset() {
        drafts = [:]
        followUps = [:]
        go(.requests)
    }

    private func go(_ new: Screen) {
        linkProblem = nil
        conversation?.isOnScreen = false
        if case .thread(let id) = new {
            if conversation?.id != id { conversation = store.conversation(id) }
            conversation?.isOnScreen = isOnScreen
        } else {
            conversation = nil
        }
        if new != .newThread { newDraft = nil }
        screen = new
    }

    func showRequests() { go(.requests) }
    func showConnectSteps() { go(.connect) }
    func show(thread id: String) { go(.thread(id)) }

    func showNewThread(_ draft: AgentDraft, on route: Route) {
        newDraft = draft
        newRoute = route
        go(.newThread)
    }

    // MARK: Drafts

    func draft(for route: Route) -> AgentDraft {
        if let draft = drafts[route] { return draft }
        let draft = AgentDraft()
        drafts[route] = draft
        return draft
    }

    func followUp(to thread: String) -> AgentDraft {
        if let draft = followUps[thread] { return draft }
        let draft = AgentDraft(followUp: thread)
        followUps[thread] = draft
        return draft
    }

    func send(_ draft: AgentDraft, _ mode: AgentMode) {
        Task {
            if let sent = await draft.send(with: store, mode, on: newRoute), draft.thread == nil,
                screen == .newThread
            {
                show(thread: sent)
            }
        }
    }

    // MARK: Links

    /// `toHistory`: with the transaction's history open, for a link that is about a change to it.
    func follow(_ reference: AgentReference, toHistory: Bool = false) {
        find(toHistory: toHistory) { [store] in try await store.destination(of: reference) }
    }

    func follow(_ item: AgentAnchor) {
        find { [store] in try await store.destination(of: item) }
    }

    private func find(
        toHistory: Bool = false, _ destination: @escaping () async throws -> AgentDestination
    ) {
        linkProblem = nil
        Task {
            do { open(try await destination(), toHistory) } catch is CancellationError {
            } catch { linkProblem = ErrorWords(error) }
        }
    }
}
