import Foundation
import Synchronization

// What Investments and a holding's page read, recorded with
// `tests/ui/server/record_investments.py`: each answer by its request, and each change with the
// answers it changed. A change nobody recorded is refused, so a test cannot pass on a guess.

extension SyntheticBackend {
    /// The household everybody shares has two brokerage accounts. `everyAccount` adds a retirement
    /// plan and an IRA whose holdings are entered in Purser, with every kind of holding.
    func answerInvestments(everyAccount: Bool = false) {
        let recorded = SyntheticInvestments(everyAccount: everyAccount)
        for path in SyntheticInvestments.paths {
            let before = handler(of: path)
            answer(path) { request in
                if let answer = try recorded.answer(request) { return answer }
                guard let before else { throw SyntheticInvestments.unrecorded(request) }
                return try before(request)
            }
        }
        guard everyAccount else { return }
        let accounts = handler(of: "/accounts")
        answer("/accounts") { request in
            guard let accounts else { throw SyntheticRefusal.unanswered(request) }
            let answer = try accounts(request)
            guard request.method == "GET" else { return answer }
            let listed = try answer.decode(JSONValue.self).elements
            return try .synthetic(.array(listed + SyntheticInvestments.accounts))
        }
        for account in SyntheticInvestments.accounts {
            guard let id = account["id"]?.stringValue else { continue }
            answer("/accounts/\(id)") { request in
                guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
                return try .synthetic(account)
            }
        }
    }
}

final class SyntheticInvestments: Sendable {
    static let paths = [
        "/holdings/portfolio", "/investments/performance", "/prices/status", "/prices/symbols",
        "/accounts/{id}/holdings/summary", "/accounts/{id}/positions", "/accounts/{id}/captures",
        "/accounts/{id}/realized-gains", "/accounts/{id}/awards", "/positions/{id}",
        "/positions/{id}/events", "/positions/{id}/lots", "/lots/{id}", "/awards/{id}",
        "/lot-dispositions/{id}/void",
    ]

    private struct Change: Decodable, Sendable {
        let method: String
        let path: String
        let body: JSONValue
        let answer: JSONValue
        let then: [String: JSONValue]
    }

    private static let recorded: [String: JSONValue] = read("answers") ?? [:]
    private static let changes: [Change] = read("changes") ?? []
    static let accounts: [JSONValue] = read("accounts") ?? []

    private static func read<T: Decodable>(_ name: String) -> T? {
        try? Coding.decoder.decode(
            T.self, from: SyntheticBackend.fixture("Investments/\(name)"))
    }

    private let everyAccount: Bool
    /// The answers that changes made since the start.
    private let changed = Mutex<[String: JSONValue]>([:])

    init(everyAccount: Bool) { self.everyAccount = everyAccount }

    /// Nil when nothing was recorded for a read.
    func answer(_ request: APIRequest) throws -> APIAnswer? {
        guard request.method == "GET" else { return try change(request) }
        let name = name(of: request)
        guard let answer = changed.withLock({ $0[name] }) ?? Self.recorded[name] else { return nil }
        if let status = answer["refused"]?.decimal.flatMap({ Int("\($0)") }) {
            return .synthetic(
                try Coding.encoder.encode(answer["body"] ?? .null), status: status)
        }
        guard !everyAccount, answer["groups"] != nil else { return try .synthetic(answer) }
        // Only the accounts of this household, and so only their group.
        return try .synthetic(answer.with(["groups": ["brokerage"]]))
    }

    private func change(_ request: APIRequest) throws -> APIAnswer {
        guard case .json(let body) = request.body,
            let change = Self.changes.first(where: {
                $0.method == request.method && $0.path == request.path && $0.body == body
            })
        else { throw Self.unrecorded(request) }
        changed.withLock { $0.merge(change.then) { $1 } }
        return try .synthetic(change.answer)
    }

    private func name(of request: APIRequest) -> String {
        var query = request.query.map { ($0.name, $0.value ?? "") }
        let isOfAll = !query.contains { $0.0 == "group" || $0.0 == "account" }
        if !everyAccount, isOfAll,
            request.path == "/holdings/portfolio" && !query.isEmpty
                || request.path == "/investments/performance"
        {
            query.append(("group", "brokerage"))
        }
        let words = query.map {
            "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) ?? $0.1)"
        }
        return words.isEmpty
            ? request.path : "\(request.path)?\(words.sorted().joined(separator: "&"))"
    }

    static func unrecorded(_ request: APIRequest) -> SyntheticRefusal {
        SyntheticRefusal(
            status: 501,
            sentence: "Synthetic data has no answer to \(request.method) \(request.path) "
                + "with these values.")
    }
}

extension JSONValue {
    fileprivate var decimal: Decimal? { if case .number(let value) = self { value } else { nil } }
}
