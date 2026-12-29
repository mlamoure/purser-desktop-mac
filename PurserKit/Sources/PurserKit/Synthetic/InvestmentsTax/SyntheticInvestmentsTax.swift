import Foundation
import Synchronization

// What the tax view, What If I Sell and Import Lots read, recorded with
// `tests/ui/server/record_investments_tax.py`: each answer by its request, and each question or
// import with the answers it changed. What nobody recorded is refused, so a test cannot pass on a
// guess.

extension SyntheticBackend {
    /// The household everybody shares has a tax view of its two accounts. `everyAccount` adds a
    /// taxable account with lots of every kind, to import into. `losesAnswers` cuts the connection
    /// after an import has gone in.
    func answerInvestmentsTax(everyAccount: Bool = false, losesAnswers: Bool = false) {
        let recorded = SyntheticInvestmentsTax(
            everyAccount: everyAccount, losesAnswers: losesAnswers)
        for path in SyntheticInvestmentsTax.paths {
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
            return try .synthetic(.array(listed + [SyntheticInvestmentsTax.account]))
        }
    }
}

final class SyntheticInvestmentsTax: Sendable {
    static let paths = [
        "/investments/tax", "/investments/tax/unsold", "/investments/tax/sales",
        "/investments/tax/sales.csv", "/positions/{id}/sell-estimate", "/positions/{id}/lots",
        "/accounts/{id}/lot-imports", "/holdings/portfolio", "/accounts/{id}/positions",
        "/accounts/{id}/captures", "/accounts/{id}/holdings/summary", account["id"]?.stringValue,
    ].compactMap { $0.map { $0.hasPrefix("/") ? $0 : "/accounts/\($0)" } }

    private struct Change: Decodable, Sendable {
        let path: String
        let body: JSONValue
        let status: Int
        let answer: JSONValue
        let then: [String: JSONValue]
    }

    /// What a preview says once its file was imported.
    private struct Again: Decodable, Sendable {
        let path: String
        let body: JSONValue
        let answer: JSONValue
    }

    private static let household: [String: JSONValue] = read("household") ?? [:]
    private static let everything: [String: JSONValue] = read("answers") ?? [:]
    private static let changes: [Change] = read("changes") ?? []
    private static let again: [Again] = read("again") ?? []
    static let account: JSONValue = read("account") ?? .null
    /// The files that were recorded, by name.
    static let files: [String: String] = read("files") ?? [:]

    private static func read<T: Decodable>(_ name: String) -> T? {
        try? Coding.decoder.decode(
            T.self, from: SyntheticBackend.fixture("InvestmentsTax/\(name)"))
    }

    private struct State {
        /// The answers that imports changed.
        var changed: [String: JSONValue] = [:]
        /// The files that went in, by their text.
        var imported: Set<String> = []
    }

    private let everyAccount: Bool
    private let losesAnswers: Bool
    private let state = Mutex(State())

    init(everyAccount: Bool, losesAnswers: Bool) {
        self.everyAccount = everyAccount
        self.losesAnswers = losesAnswers
    }

    /// Nil when nothing was recorded for a request, which another part of the household may answer.
    func answer(_ request: APIRequest) throws -> APIAnswer? {
        guard request.method == "GET" else { return try change(request) }
        let name = name(of: request)
        let recorded =
            everyAccount
            ? state.withLock { $0.changed[name] } ?? Self.everything[name]
            : Self.household[name]
                ?? (request.path.hasPrefix("/positions/") ? Self.everything[name] : nil)
        guard let recorded else { return nil }
        if let file = recorded["file"]?.stringValue {
            return APIAnswer(status: 200, body: Data(file.utf8), contentType: "text/csv")
        }
        return try .synthetic(recorded)
    }

    private func change(_ request: APIRequest) throws -> APIAnswer? {
        guard request.method == "POST", let body = try Self.body(of: request) else { return nil }
        let text = body["content"]?.stringValue
        if let text, state.withLock({ $0.imported.contains(text) }),
            let now = Self.again.first(where: {
                $0.path == request.path && Self.isSame($0.body, body, day: $0.answer["as_of"])
            })
        {
            return try .synthetic(now.answer)
        }
        guard
            let change = Self.changes.first(where: {
                $0.path == request.path && Self.isSame($0.body, body, day: $0.answer["as_of"])
            })
        else { return nil }
        if let text, body["dry_run"] == .bool(false), change.status == 200 {
            state.withLock {
                $0.imported.insert(text)
                $0.changed.merge(change.then) { $1 }
            }
            if losesAnswers { throw PurserError.unreachable("The connection was lost.") }
        }
        return .synthetic(try Coding.encoder.encode(change.answer), status: change.status)
    }

    /// The server's own day can be named in an import or left out.
    private static func isSame(_ recorded: JSONValue, _ body: JSONValue, day: JSONValue?) -> Bool {
        guard recorded != body else { return true }
        guard case .object(var dated) = recorded, dated["content"] != nil,
            dated["as_of"] == nil, let day
        else { return false }
        dated["as_of"] = day
        return .object(dated) == body
    }

    private static func body(of request: APIRequest) throws -> JSONValue? {
        switch request.body {
        case .json(let body): body
        case .data(let data, _): try Coding.decoder.decode(JSONValue.self, from: data)
        case nil: nil
        }
    }

    private func name(of request: APIRequest) -> String {
        // The shared household has brokerage accounts only.
        let query = request.query.filter { everyAccount || $0.name != "group" }
            .map { "\($0.name)=\($0.value ?? "")" }.sorted().joined(separator: "&")
        return query.isEmpty ? request.path : "\(request.path)?\(query)"
    }
}
