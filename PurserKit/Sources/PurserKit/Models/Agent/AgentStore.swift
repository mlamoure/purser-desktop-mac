import Foundation
import Observation

/// The agent's side of the app, one for every window: how the agent is, what waits for it, the
/// requests and the changes the person waits for. It talks to the person's Purser server only,
/// never to the agent, and it follows the session's sign-in.
@MainActor @Observable public final class AgentStore {
    /// Nil until it is read.
    public private(set) var summary: AgentSummary?
    public private(set) var settings: AgentSettings?
    /// Open requests first, then the newest.
    public var threads: [AgentThreadItem] { newest + older }
    public private(set) var hasReadThreads = false
    public private(set) var hasOlderThreads = false
    public private(set) var isReadingOlder = false
    public private(set) var threadsProblem: ErrorWords?
    public private(set) var follows: [AgentFollow] = []
    public private(set) var pins = AgentPins()
    private var questions: AgentQuestions?
    private var newest: [AgentThreadItem] = []
    private var older: [AgentThreadItem] = []
    /// A transaction's payee, amount and day, by ID: an answer may name three rows of one payee.
    private var rowWords: [String: String] = [:]

    /// Hears of each answer once, however many windows show it.
    @ObservationIgnored public var onAnswer: ((AgentThreadItem) -> Void)?

    @ObservationIgnored private unowned let session: AppSession
    @ObservationIgnored private var reads: Reads?
    @ObservationIgnored private var watches: [Watch] = []
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var morePins: Task<Void, Never>?
    @ObservationIgnored private var lapse: Task<Void, Never>?
    @ObservationIgnored private var isReadingQuestions = false
    @ObservationIgnored private var askedRows: Set<String> = []
    @ObservationIgnored private let shown = NSHashTable<AgentConversation>.weakObjects()

    init(session: AppSession) {
        self.session = session
        following = Task { [weak self, weak session] in
            let signIns = Observations { [weak session] in session?.reads }
            for await reads in signIns {
                guard let self else { return }
                if reads === self.reads { continue }
                end()
                if let reads { begin(reads) }
            }
        }
    }

    isolated deinit {
        following?.cancel()
        morePins?.cancel()
        lapse?.cancel()
    }

    // MARK: How the agent is

    public var name: String { summary?.agent.name ?? "Agent" }

    /// The agent's controls are shown. Until the server says otherwise they are.
    public var isEnabled: Bool { settings?.isEnabled ?? true }

    /// An agent has connected at least once, so a question has somebody to go to.
    public var canAsk: Bool {
        guard let summary, isEnabled else { return false }
        return summary.agent.presence != .never
    }

    public var neverConnected: Bool { summary?.agent.presence == .never }

    // MARK: Reading

    private func begin(_ reads: Reads) {
        self.reads = reads
        watches = [
            reads.watch(.get("/agent-requests/summary"), as: AgentSummary.self) { [weak self] in
                if let summary = try? $0.get() { self?.summary = summary }
            },
            reads.watch(.get("/config/agent-ui"), as: AgentSettings.self) { [weak self] in
                if let settings = try? $0.get() { self?.settings = settings }
            },
            reads.watch(Self.page(), as: [AgentThreadItem].self) { [weak self] in
                self?.take(threads: $0)
            },
            reads.watch(Self.pinPage(), as: [AgentThreadItem].self) { [weak self] in
                if let items = try? $0.get() { self?.take(pins: items) }
            },
        ]
    }

    private func end() {
        reads = nil
        watches = []
        morePins?.cancel()
        lapse?.cancel()
        summary = nil
        settings = nil
        newest = []
        older = []
        hasReadThreads = false
        hasOlderThreads = false
        isReadingOlder = false
        threadsProblem = nil
        follows = []
        pins = AgentPins()
        questions = nil
        isReadingQuestions = false
        rowWords = [:]
        askedRows = []
    }

    private static func page(after last: AgentThreadItem? = nil) -> APIRequest {
        var query = [("limit", "\(AgentLimits.threads)")]
        if let last {
            query += cursor(last) + [("before_open", last.status.isOpen ? "true" : "false")]
        }
        return .get("/agent-requests", query: query)
    }

    private static func pinPage(after last: AgentThreadItem? = nil) -> APIRequest {
        let query = [("for_pins", "true"), ("limit", "\(AgentLimits.pins)")]
        return .get("/agent-requests", query: query + (last.map(cursor) ?? []))
    }

    private static func cursor(_ last: AgentThreadItem) -> [(String, String)] {
        [("before", Timestamps().encode(last.createdAt)), ("before_id", last.id)]
    }

    private func take(threads result: Result<[AgentThreadItem], PurserError>) {
        switch result {
        case .success(let new):
            let ids = Set(new.map(\.id))
            let before = Dictionary(threads.map { ($0.id, $0) }) { first, _ in first }
            // One that a newer request pushed off the page is still in the list.
            let pushedOff =
                new.count == AgentLimits.threads ? newest.filter { !ids.contains($0.id) } : []
            let isFirstPage = older.isEmpty && pushedOff.isEmpty
            older = pushedOff + older.filter { !ids.contains($0.id) }
            newest = new
            if isFirstPage { hasOlderThreads = new.count == AgentLimits.threads }
            threadsProblem = nil
            guard hasReadThreads else {
                hasReadThreads = true
                return
            }
            for item in new {
                guard let answered = item.answeredAt, let old = before[item.id],
                    answered > old.answeredAt ?? .distantPast
                else { continue }
                onAnswer?(item)
            }
        case .failure(let error): threadsProblem = ErrorWords(error)
        }
    }

    /// Show Older Threads.
    public func readOlderThreads() async {
        guard let client = session.client, let reads, let last = threads.last, !isReadingOlder
        else { return }
        isReadingOlder = true
        defer { isReadingOlder = false }
        do {
            let page = try await client.get(Self.page(after: last), as: [AgentThreadItem].self)
            guard reads === self.reads else { return }
            let ids = Set(threads.map(\.id))
            older += page.filter { !ids.contains($0.id) }
            hasOlderThreads = page.count == AgentLimits.threads
            threadsProblem = nil
        } catch {
            if reads === self.reads { threadsProblem = ErrorWords(error) }
        }
    }

    private func take(pins first: [AgentThreadItem]) {
        morePins?.cancel()
        morePins = Task { [weak self, client = session.client] in
            var items = first
            var page = first
            while page.count == AgentLimits.pins, let last = page.last, let client {
                guard
                    let next = try? await client.get(
                        Self.pinPage(after: last), as: [AgentThreadItem].self)
                else { break }
                page = next
                items += next
            }
            if Task.isCancelled { return }
            self?.show(AgentPins(items))
        }
    }

    private func show(_ new: AgentPins) {
        if new != pins { pins = new }
        lapse?.cancel()
        // Nothing tells the app that a week has passed.
        guard let first = new.lapses else { return }
        lapse = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, first.timeIntervalSinceNow)))
            if !Task.isCancelled { self?.reads?.refresh("/agent-requests") }
        }
    }

    // MARK: Asking

    public func suggestions(_ mode: AgentMode, for items: [AgentAnchor]) -> [String] {
        questions?.suggestions(mode, for: items) ?? []
    }

    /// Reads the starting questions once. Asking never waits for them, and a read that failed is
    /// tried again with the next question.
    public func readQuestions() async {
        guard questions == nil, !isReadingQuestions, let client = session.client, let reads
        else { return }
        isReadingQuestions = true
        let read = try? await client.get(
            .get("/agent-requests/questions"), as: AgentQuestions.self)
        guard reads === self.reads else { return }
        isReadingQuestions = false
        questions = read
    }

    /// Sends a question or a change about `items`, asked on the page at `route`.
    @discardableResult
    public func ask(
        _ mode: AgentMode, _ text: String, about items: [AgentAnchor], on route: Route
    ) async throws -> AgentThread {
        let thread = try await write(
            .json(
                "POST", "/agent-requests",
                [
                    "mode": .string(mode.rawValue), "text": .string(text),
                    "anchors": .array(items.prefix(AgentLimits.items).map(\.sent)),
                    "view": ["route": .string(route.webPage)],
                ]), as: AgentThread.self)
        if thread.mode == .change { follow(thread.id, after: 0) }
        refresh(thread.id)
        return thread
    }

    public func reply(to id: String, _ mode: AgentMode, _ text: String) async throws {
        let thread = try await write(
            .json(
                "POST", "/agent-requests/\(id)/reply",
                ["text": .string(text), "mode": .string(mode.rawValue)]), as: AgentThread.self)
        if mode == .change { follow(id, after: thread.latestMessage?.seq ?? 0) }
        refresh(id)
    }

    /// Sends a closed request again, as a new one.
    public func resend(_ id: String) async throws -> AgentThread {
        let thread = try await write(
            APIRequest(method: "POST", path: "/agent-requests/\(id)/resend"),
            as: AgentThread.self)
        if thread.mode == .change { follow(thread.id, after: 0) }
        refresh(thread.id)
        return thread
    }

    /// Takes everything out of the queue that no agent has taken yet.
    public func clearQueue() async throws {
        _ = try await write(
            APIRequest(method: "POST", path: "/agent-requests/clear"), as: JSONValue.self)
        reads?.refresh("/agent-requests/summary", "/agent-requests")
        // Any of them may be open somewhere.
        for item in threads where item.status == .queued {
            reads?.refresh("/agent-requests/\(item.id)")
        }
    }

    /// For the whole household. Settings brings them back.
    public func hideTools() async throws {
        _ = try await write(
            .json("PUT", "/config", ["agent_ui_enabled": false]), as: JSONValue.self)
        reads?.refresh("/config/agent-ui")
    }

    func markSeen(_ id: String, answer: String) async throws {
        _ = try await write(
            .json("POST", "/agent-requests/\(id)/seen", ["answer_id": .string(answer)]),
            as: JSONValue.self)
        refresh(id)
    }

    private func write<T: Decodable>(_ request: APIRequest, as type: T.Type) async throws -> T {
        guard let client = session.client else { throw CancellationError() }
        return try await client.write(request).decode(type)
    }

    private func refresh(_ id: String) {
        reads?.refresh(
            "/agent-requests/summary", "/agent-requests", "/agent-requests/\(id)",
            "/agent-requests/\(id)/changes")
    }

    func refreshChanges(of id: String) { reads?.refresh("/agent-requests/\(id)/changes") }

    // MARK: One request

    /// Nil while signed out.
    public func conversation(_ id: String) -> AgentConversation? {
        guard let reads else { return nil }
        let conversation = AgentConversation(id: id, store: self, reads: reads)
        shown.add(conversation)
        return conversation
    }

    /// Reads everything about the agent now. The synthetic agent has no live socket to say that it
    /// did something.
    func readAgain() {
        reads?.refresh(
            "/agent-requests/summary", "/config/agent-ui", "/agent-requests", "/transactions")
        for conversation in shown.allObjects {
            reads?.refresh(
                "/agent-requests/\(conversation.id)", "/agent-requests/\(conversation.id)/changes")
        }
    }

    private func follow(_ id: String, after seq: Int) {
        if let known = follows.first(where: { $0.id == id }) {
            known.follow(after: seq)
        } else if let conversation = conversation(id) {
            follows.append(AgentFollow(conversation, after: seq))
        }
    }

    /// Puts a result away. A request with nothing more to say is no longer followed.
    public func dismiss(_ result: AgentFollow.Result) {
        for follow in follows { follow.dismiss(result.id) }
        follows.removeAll(where: \.isOver)
    }

    // MARK: Rows

    func readReferences(of thread: AgentThread) {
        guard let client = session.client else { return }
        for reference in thread.entries.flatMap(\.references)
        where reference.kind == "transaction" && askedRows.insert(reference.id).inserted {
            Task { [weak self] in
                let row = try? await client.get(
                    .get("/transactions/\(reference.id)"), as: JSONValue.self)
                guard let self, let row, let words = words(ofRow: row, reference.label) else {
                    return
                }
                rowWords[reference.id] = words
            }
        }
    }

    private func words(ofRow row: JSONValue, _ label: String) -> String? {
        guard let amount = row["amount"]?.stringValue.flatMap(Money.init),
            let day = row["date"]?.stringValue.flatMap(LedgerDay.init)
        else { return nil }
        let payee = [row["payee"], row["description"]].lazy
            .compactMap { $0?.stringValue }.first { !$0.isEmpty }
        let currency = row.ownPosting?["currency"]?.stringValue
        let written =
            currency.map { session.values.money(amount, currency: $0) }
            ?? session.values.agentLabel(amount.string)
        return "\(payee ?? label) · \(written) · \(session.values.day(day))"
    }

    /// What a link to a row says.
    public func words(for reference: AgentReference) -> String {
        rowWords[reference.id] ?? session.values.agentLabel(reference.label)
    }

    /// What an item of a question is called.
    public func words(for item: AgentAnchor) -> String { session.values.agentLabel(item.label) }

    public func destination(of reference: AgentReference) async throws -> AgentDestination {
        guard let client = session.client else { throw CancellationError() }
        return try await client.destination(of: reference)
    }

    public func destination(of item: AgentAnchor) async throws -> AgentDestination {
        guard let client = session.client else { throw CancellationError() }
        return try await client.destination(of: item)
    }

    /// What a request changed, as Show What Changed lists it.
    public func record(of changes: AgentChanges) -> AgentRecord {
        AgentRecord(changes, name: name, values: session.values)
    }
}

/// The rows that carry the agent's sign, and the request each opens: the newest about it that is
/// open or was answered in the last seven days.
public struct AgentPins: Hashable, Sendable {
    private var transactions: [String: String] = [:]
    private var holdings: [String: String] = [:]
    /// When the first of them is over.
    let lapses: Date?

    init(_ items: [AgentThreadItem] = []) {
        lapses = items.compactMap(\.pinLapses).min()
        // The server lists the newest first.
        for item in items {
            for id in item.transactions where transactions[id] == nil { transactions[id] = item.id }
            for holding in item.holdings {
                let key = Self.key(holding.symbol, holding.accountID)
                if holdings[key] == nil { holdings[key] = item.id }
            }
        }
    }

    public var hasTransactions: Bool { !transactions.isEmpty }
    public func thread(ofTransaction id: String) -> String? { transactions[id] }

    /// Without an account, the holding across all of them.
    public func thread(ofHolding symbol: String, account: String?) -> String? {
        holdings[Self.key(symbol, account)]
    }

    private static func key(_ symbol: String, _ account: String?) -> String {
        "\(account ?? "*")|\(symbol)"
    }
}
