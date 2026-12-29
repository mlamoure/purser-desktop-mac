import Foundation
import Observation

/// One request, read live: what was said, and what changed. A pane shows one, and the store keeps
/// one for each change the person waits for.
@MainActor @Observable public final class AgentConversation: Identifiable {
    public nonisolated let id: String
    public private(set) var thread: AgentThread?
    public private(set) var changes: AgentChanges?
    /// Why the last read failed. What was read before still stands.
    public private(set) var problem: ErrorWords?
    public private(set) var changesProblem: ErrorWords?
    /// Why the answer still counts as new, when the server could not be told.
    public private(set) var seenProblem: ErrorWords?

    /// Whether the person can see it. An answer they can see is no longer new, for anyone.
    @ObservationIgnored public var isOnScreen = false { didSet { markSeen() } }

    @ObservationIgnored private weak var store: AgentStore?
    @ObservationIgnored private var watches: [Watch] = []
    @ObservationIgnored private var askedChangesFor: String?
    @ObservationIgnored private var toldSeen: Set<String> = []

    init(id: String, store: AgentStore, reads: Reads) {
        self.id = id
        self.store = store
        watches = [
            reads.watch(.get("/agent-requests/\(id)"), as: AgentThread.self) { [weak self] in
                self?.take($0)
            },
            reads.watch(.get("/agent-requests/\(id)/changes"), as: AgentChanges.self) {
                [weak self] in self?.take(changes: $0)
            },
        ]
    }

    private func take(_ result: Result<AgentThread, PurserError>) {
        switch result {
        case .success(let new):
            thread = new
            problem = nil
            store?.readReferences(of: new)
            markSeen()
            // What was read before the answer does not count what the answer did.
            if let answer = new.latestAnswer?.id, answer != askedChangesFor,
                changes?.knows(answer) != true
            {
                askedChangesFor = answer
                store?.refreshChanges(of: id)
            }
        case .failure(let error): problem = ErrorWords(error)
        }
    }

    private func take(changes result: Result<AgentChanges, PurserError>) {
        switch result {
        case .success(let new):
            changes = new
            changesProblem = nil
        case .failure(let error): changesProblem = ErrorWords(error)
        }
    }

    private func markSeen() {
        guard isOnScreen, let answer = thread?.unseenAnswer, toldSeen.insert(answer.id).inserted
        else { return }
        Task { await tellSeen(answer.id) }
    }

    /// Mark Answer Seen, after telling the server failed.
    public func markSeenAgain() async {
        if let answer = thread?.unseenAnswer { await tellSeen(answer.id) }
    }

    private func tellSeen(_ answer: String) async {
        do {
            try await store?.markSeen(id, answer: answer)
            seenProblem = nil
        } catch is CancellationError {
        } catch {
            seenProblem = ErrorWords(error)
        }
    }

    /// Rows an answer changed; nil until it is known.
    public func changed(by answer: AgentEntry) -> Int? { changes?.count(ofAnswer: answer.id) }

    /// Whether there is a record to show.
    public var hasChangesToShow: Bool {
        guard let answer = thread?.latestAnswer else { return false }
        return answer.mode == .change || (changes?.total ?? 0) > 0
    }
}

/// A change the person asked for, followed until they dismiss its result.
@MainActor @Observable public final class AgentFollow: Identifiable {
    /// The agent has it now.
    public struct Work: Hashable, Sendable {
        public let firstLine: String
        public let changed: Int?
    }

    /// The agent answered.
    public struct Result: Hashable, Sendable, Identifiable {
        public let answer: AgentEntry
        public let changed: Int
        public var id: String { answer.id }
    }

    public let conversation: AgentConversation
    /// Only answers after this one are results: a follow-up has its own.
    fileprivate(set) var after: Int
    fileprivate(set) var dismissed: Set<String> = []

    public nonisolated var id: String { conversation.id }

    init(_ conversation: AgentConversation, after: Int) {
        self.conversation = conversation
        self.after = after
    }

    public var work: Work? {
        guard let thread = conversation.thread, thread.status == .claimed else { return nil }
        // A follow-up written since the agent took the request is not what it works on.
        let message = thread.entries.last { entry in
            entry.kind == .person && (thread.claimedAt.map { entry.at <= $0 } ?? true)
        }
        guard let message, message.seq >= after, (message.mode ?? thread.mode) == .change
        else { return nil }
        return Work(
            firstLine: AgentWords.firstLine(message.text), changed: conversation.changes?.soFar)
    }

    private var answers: [AgentEntry] {
        (conversation.thread?.entries ?? []).filter {
            $0.kind == .answer && $0.mode == .change && $0.seq > after
                && !dismissed.contains($0.id)
        }
    }

    public var results: [Result] {
        guard let changes = conversation.changes else { return [] }
        return answers.map { Result(answer: $0, changed: changes.count(ofAnswer: $0.id)) }
    }

    func dismiss(_ answer: String) { dismissed.insert(answer) }

    func follow(after seq: Int) { after = seq }

    var isOver: Bool { conversation.thread?.status == .answered && answers.isEmpty }
}
