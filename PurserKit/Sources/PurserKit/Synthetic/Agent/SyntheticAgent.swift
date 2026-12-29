import Foundation
import Synchronization

/// The synthetic server's side of the agent requests, and the agent that answers them.
///
/// It keeps a request's life as the server does: queued, claimed, answered, and back to the queue
/// with a follow-up; expired or cleared, and sent again as a new one. In the app the agent plays
/// itself (`play`). A test plays it by hand: `connect`, `claimNext`, `say`, `rename`, `answer`.
public final class SyntheticAgent: Sendable {
    struct Request {
        let id: String
        var mode: String
        var status = "queued"
        let anchors: [JSONValue]
        let view: JSONValue
        let createdAt: Date
        var queuedAt: Date
        var claimedAt: Date?
        /// The last entry when the agent took it: a follow-up after it waits for its own answer.
        var claimedAfter = 0
        var answeredAt: Date?
        var seenAt: Date?
        var outcome: String?
        var entries: [JSONValue] = []
        var isFollowUp = false
        var reported: [JSONValue] = []
        var record: [JSONValue] = []
        var counts: [String: JSONValue] = [:]
        var active = 0

        var isOpen: Bool { status == "queued" || status == "claimed" }

        func last(_ kinds: String...) -> JSONValue? {
            entries.last { kinds.contains($0["kind"]?.stringValue ?? "") }
        }
    }

    struct State {
        var presence = "connected"
        var name = "Ledger Helper"
        var tokenName: String? = "example-agent"
        var icon: String?
        var lastHeard: Date? = Date()
        var isEnabled = true
        var requests: [Request] = []
        var serial = 0
        /// Refuses the next writes of a person, as a server in trouble does.
        var refusal: String?
    }

    static let person = "Suite Admin"

    private let state = Mutex(State())
    private let register: SyntheticRegister
    /// Tells the app that something moved, where there is no live socket to do it.
    private let onMove = Mutex<(@Sendable () -> Void)?>(nil)

    init(register: SyntheticRegister) { self.register = register }

    func with<T: Sendable>(_ body: (inout sending State) throws -> sending T) rethrows -> T {
        try state.withLock(body)
    }

    private func moved() { onMove.withLock { $0 }?() }

    // MARK: Playing the agent

    /// How the agent is when the app starts: `never`, `away` or `manual`. Otherwise it is
    /// connected and answers by itself, a moment after each request.
    func play(_ part: String?, onMove tell: @escaping @Sendable () -> Void) {
        onMove.withLock { $0 = tell }
        switch part {
        case "never": neverConnected()
        case "away": disconnect()
        case "manual": break
        default:
            Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1.5))
                    guard let self else { return }
                    await self.playOnce(pause: .seconds(1.5))
                }
            }
        }
    }

    func neverConnected() {
        with {
            $0.presence = "never"
            $0.lastHeard = nil
            $0.tokenName = nil
        }
        moved()
    }

    func connect() {
        with { Self.hear(&$0) }
        moved()
    }

    func disconnect() {
        with {
            $0.presence = "disconnected"
            $0.lastHeard = Date(timeIntervalSinceNow: -600)
        }
        moved()
    }

    func refuseWrites(_ sentence: String?) { with { $0.refusal = sentence } }

    /// Takes the request that waited longest.
    @discardableResult
    func claimNext() -> String? {
        let id: String? = with { state in
            Self.hear(&state)
            let waiting = state.requests.indices.filter { state.requests[$0].status == "queued" }
            guard
                let next = waiting.min(by: {
                    state.requests[$0].queuedAt < state.requests[$1].queuedAt
                })
            else { return nil }
            state.requests[next].status = "claimed"
            state.requests[next].claimedAt = Date()
            state.requests[next].claimedAfter = state.serial
            state.requests[next].active = 0
            return state.requests[next].id
        }
        moved()
        return id
    }

    func say(_ text: String, in id: String) {
        with { state in
            Self.hear(&state)
            let entry = Self.entry("activity", text, &state)
            if let index = state.index(id) { state.requests[index].entries.append(entry) }
        }
        moved()
    }

    /// Renames a transaction's payee. Purser's record of every claimed request has it.
    func rename(_ transaction: String, to payee: String) {
        guard let before = register.transaction(transaction)?["payee"] else { return }
        register.change { rows in
            if let index = rows.firstIndex(where: { $0.id == transaction }) {
                rows[index].payee = payee
            }
        }
        with { state in
            let audit = Self.identifier(&state)
            for index in state.requests.indices where state.requests[index].status == "claimed" {
                state.requests[index].active += 1
                state.requests[index].record.append([
                    "audit_id": .string(audit), "seq": nil, "at": Self.time(Date()),
                    "entity_type": "transaction", "entity_id": .string(transaction),
                    "action": "transaction.update_transaction", "before": ["payee": before],
                    "after": ["payee": .string(payee)],
                    "undo": ["tool": "update_transaction", "arguments": [:]],
                ])
            }
        }
        moved()
    }

    /// Answers a request it took. `changed` are the transactions it says it changed.
    func answer(
        _ id: String, _ text: String, about transactions: [String] = [],
        changed: [String] = [], suggesting change: String? = nil, couldNot: Bool = false
    ) {
        func label(_ id: String) -> JSONValue { register.label(id).map { .string($0) } ?? nil }
        let references = transactions.map { id -> JSONValue in
            ["kind": "transaction", "id": .string(id), "label": label(id)]
        }
        let reported = changed.map { id -> JSONValue in
            [
                "kind": "transaction", "id": .string(id), "label": label(id), "not_found": false,
                "note": "Renamed the payee",
            ]
        }
        with { state in
            Self.hear(&state)
            guard let index = state.index(id), state.requests[index].status == "claimed" else {
                return
            }
            var request = state.requests[index]
            let outcome = couldNot ? "could_not" : "answered"
            let entry = Self.entry("answer", text, &state).with([
                "refs": .array(references), "mode": .string(request.mode),
                "outcome": .string(outcome),
                "suggested_change": change.map { .string($0) } ?? nil,
            ])
            let answer = entry["id"] ?? nil
            let hasFollowUp = request.entries.contains {
                $0["kind"] == "reply" && $0.seq > request.claimedAfter
            }
            request.entries.append(entry)
            request.reported += reported.map { $0.with(["answer_id": answer]) }
            request.counts[answer.stringValue ?? ""] = .number(Decimal(request.active))
            request.active = 0
            request.answeredAt = Date()
            request.outcome = outcome
            request.seenAt = nil
            request.claimedAt = nil
            if hasFollowUp { request.queue() } else { request.status = "answered" }
            state.requests[index] = request
        }
        moved()
    }

    /// The days a request may wait have passed.
    func expireQueue() {
        with { state in
            for index in state.requests.indices where state.requests[index].status == "queued" {
                state.requests[index].status = "expired"
            }
        }
        moved()
    }

    /// Takes the next request and answers it: a question about its first item, and a change by
    /// renaming the transaction it is about.
    func playOnce(pause: Duration = .zero) async {
        guard with({ $0.requests.contains { $0.status == "queued" } }), let id = claimNext()
        else { return }
        let (mode, items) = with { state -> (String, [JSONValue]) in
            guard let request = state.index(id).map({ state.requests[$0] }) else { return ("", []) }
            return (request.mode, request.anchors)
        }
        try? await Task.sleep(for: pause)
        say("Reading the register", in: id)
        try? await Task.sleep(for: pause)
        let transactions = items.compactMap { $0["transaction_id"]?.stringValue }
        guard mode == "change" else {
            let label = (items.first?["label"] ?? items.first?["title"])?.stringValue ?? "this"
            answer(
                id,
                "About **\(label)**:\n\n- It matches the usual amount.\n- Nothing looks unusual.",
                about: transactions, suggesting: "mark it reviewed")
            return
        }
        // A page has no row of its own, so the change is to the newest one.
        let isPage = items.first?["kind"] == "page"
        guard let row = transactions.first ?? (isPage ? register.newest : nil),
            let payee = register.transaction(row)?["payee"]?.stringValue
        else {
            answer(id, "There was nothing here I could change.", couldNot: true)
            return
        }
        rename(row, to: "\(payee) (reviewed)")
        try? await Task.sleep(for: pause)
        answer(
            id, "Renamed the payee to **\(payee) (reviewed)**.", about: [row], changed: [row])
    }

    // MARK: Pieces

    private static func hear(_ state: inout State) {
        state.presence = "connected"
        state.lastHeard = Date()
        if state.tokenName == nil { state.tokenName = "example-agent" }
    }

    static func identifier(_ state: inout State) -> String {
        state.serial += 1
        let digits = String(state.serial)
        return "00000000-fa4e-4000-8000-" + String(repeating: "0", count: 12 - digits.count)
            + digits
    }

    static func time(_ date: Date?) -> JSONValue {
        date.map { .string(Timestamps().encode($0)) } ?? nil
    }

    static func entry(
        _ kind: String, _ text: String, author: String? = nil, _ state: inout State
    ) -> JSONValue {
        let id = identifier(&state)
        return [
            "id": .string(id), "seq": .number(Decimal(state.serial)), "at": time(Date()),
            "kind": .string(kind), "author_name": author.map { .string($0) } ?? nil,
            "text": .string(text), "refs": [], "suggested_change": nil, "mode": nil,
            "outcome": nil,
        ]
    }
}

extension SyntheticAgent.Request {
    /// Back in the queue, for a follow-up.
    mutating func queue() {
        status = "queued"
        mode = last("question", "reply")?["mode"]?.stringValue ?? mode
        queuedAt = Date()
        isFollowUp = true
    }
}

extension SyntheticAgent.State {
    func index(_ id: String) -> Int? { requests.firstIndex { $0.id == id } }
}

extension JSONValue {
    fileprivate var seq: Int {
        if case .number(let seq)? = self["seq"] { (seq as NSDecimalNumber).intValue } else { 0 }
    }
}
