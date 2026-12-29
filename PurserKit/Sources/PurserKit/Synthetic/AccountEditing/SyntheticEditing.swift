import Foundation
import Synchronization

/// The changes a person makes to the rows of the synthetic account, as the server answered them:
/// `Fixtures/AccountEditing/changes`, recorded by `tests/ui/server/record_editing.py`.
///
/// Only a request that was recorded, with the same body, is answered. So a page that sends
/// something else than the server was sent fails here too.
final class SyntheticEditing: Sendable {
    /// One change: the request, its answer, and the rows as they are after it.
    private struct Step: Decodable, Sendable {
        struct Changed: Decodable, Sendable {
            let row: JSONValue
            /// The row above it.
            let after: String?
        }
        let method: String
        let path: String
        let body: JSONValue?
        let status: Int
        let answer: JSONValue
        let rows: [Changed]
        let gone: [String]
        let reads: [String: JSONValue]
    }

    private struct Recording: Decodable, Sendable {
        let start: [String: JSONValue]
        let steps: [Step]
    }

    private struct State {
        var reads: [String: JSONValue]
        /// The steps that were made: the same request later is answered by the next one.
        var made: Set<Int> = []
    }

    private let steps: [Step]
    private let state: Mutex<State>
    private let account: SyntheticAccount

    init(_ account: SyntheticAccount) {
        // The file is part of the package, and a test reads it.
        guard let data = try? SyntheticBackend.fixture("AccountEditing/changes"),
            let recording = try? Coding.decoder.decode(Recording.self, from: data)
        else { preconditionFailure("unreadable fixture AccountEditing/changes.json") }
        self.account = account
        steps = recording.steps
        state = Mutex(State(reads: recording.start))
    }

    /// The paths of the changes, a row's or a card's id as `{id}`.
    static let writes = [
        "/transactions", "/transactions/transfer", "/transactions/{id}", "/transactions/{id}/memo",
        "/transactions/{id}/edit-preview", "/transactions/{id}/edit-apply",
        "/transactions/{id}/split", "/transactions/{id}/void", "/transactions/{id}/restore",
        "/transactions/{id}/post", "/matching/{id}/confirm", "/matching/{id}/reject",
        "/matching/confirm-transfer", "/suggestions/{id}/decide", "/expected/{id}/{verb}",
    ]
    static let reads = [
        "/transactions/{id}/split/candidates", "/matching/transfer-candidates",
        "/suggestions/{id}",
    ]

    /// Nil when this change was not recorded.
    func change(_ request: APIRequest) throws -> APIAnswer? {
        guard request.method != "GET" else { return nil }
        var body: JSONValue?
        if case .json(let sent) = request.body { body = sent.withoutRetryKey }
        let step = state.withLock { state -> Step? in
            let found = steps.indices.filter {
                steps[$0].method == request.method && steps[$0].path == request.path
                    && Self.isNothing(steps[$0].body) == (body == nil)
                    && (body == nil || steps[$0].body?.withoutRetryKey == body)
            }
            guard let place = found.first(where: { !state.made.contains($0) }) ?? found.last
            else { return nil }
            state.made.insert(place)
            let step = steps[place]
            for changed in step.rows {
                state.reads["/transactions/\(changed.row["id"]?.stringValue ?? "")"] = nil
            }
            state.reads.merge(step.reads) { $1 }
            if step.status < 300, request.path.hasPrefix("/matching/") {
                let match = JSONValue.string(request.segment(1))
                state.reads["/matching/proposed"] = .array(
                    (state.reads["/matching/proposed"]?.elements ?? []).filter {
                        $0["id"] != match
                    })
            }
            return step
        }
        guard let step else { return nil }
        account.change(step.rows.map { ($0.row, $0.after) }, gone: step.gone)
        return .synthetic(try Coding.encoder.encode(step.answer), status: step.status)
    }

    /// Nil when this was not read while recording.
    func read(_ request: APIRequest) throws -> APIAnswer? {
        guard request.method == "GET" else { return nil }
        let query = request.query.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&")
        return try state.withLock { state in
            state.reads[request.path + (query.isEmpty ? "" : "?\(query)")]
                ?? state.reads[request.path]
        }.map { try .synthetic($0) }
    }

    func proposed() -> [JSONValue] {
        state.withLock { $0.reads["/matching/proposed"]?.elements ?? [] }
    }

    func linkPreview(_ request: APIRequest) throws -> APIAnswer? {
        guard case .json(let body) = request.body else { return nil }
        let name = "/matching/link-preview \(body["counts"] == true ? "True" : "False")"
        guard let recorded = state.withLock({ $0.reads[name] }),
            Set(recorded["ids"]?.elements ?? []) == Set(body["transaction_ids"]?.elements ?? []),
            let answer = recorded["answer"]
        else { return nil }
        return try .synthetic(answer)
    }

    private static func isNothing(_ body: JSONValue?) -> Bool { body == nil || body == .null }
}

extension JSONValue {
    /// The retry key is another one each time.
    fileprivate var withoutRetryKey: JSONValue {
        guard case .object(var fields) = self else { return self }
        fields["retry_key"] = nil
        return .object(fields)
    }
}

extension SyntheticBackend {
    /// Puts the recorded changes before what answers these paths already.
    func answerAccountEditing(_ account: SyntheticAccount) {
        let editing = SyntheticEditing(account)
        func first(_ path: String, _ own: @escaping @Sendable (APIRequest) throws -> APIAnswer?) {
            let other = handler(of: path)
            answer(path) { request in
                if let answer = try own(request) { return answer }
                guard let other else { throw SyntheticRefusal.unanswered(request) }
                return try other(request)
            }
        }
        for path in SyntheticEditing.writes {
            first(path) { try editing.change($0) ?? editing.read($0) }
        }
        for path in SyntheticEditing.reads { first(path, editing.read) }
        first("/matching/link-preview", editing.linkPreview)
        let proposed = handler(of: "/matching/proposed")
        answer("/matching/proposed") { request in
            guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
            let others = try proposed?(request).decode(JSONValue.self).elements ?? []
            return try .synthetic(.array(others + editing.proposed()))
        }
    }
}
