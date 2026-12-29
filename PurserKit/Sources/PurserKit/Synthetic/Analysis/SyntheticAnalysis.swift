import Foundation
import Synchronization

// What Performance and Allocation read beside what the holdings do, recorded with
// `tests/ui/server/record_analysis.py`: each answer by its request, and each change with the answers
// it changed. A change nobody recorded is refused, so a test cannot pass on a guess.

extension SyntheticBackend {
    /// Comes after `answerInvestments`, which keeps answering what it recorded.
    func answerAnalysis(everyAccount: Bool = false) {
        let recorded = SyntheticAnalysis(everyAccount: everyAccount)
        for path in SyntheticAnalysis.paths {
            let before = handler(of: path)
            answer(path) { request in
                guard request.method == "GET" else { return try recorded.change(request) }
                if let answer = try recorded.changed(request) { return answer }
                // The holdings know nothing of the second benchmark.
                if path == "/prices/status", let answer = try recorded.answer(request) {
                    return answer
                }
                do {
                    guard let before else { throw SyntheticInvestments.unrecorded(request) }
                    return try before(request)
                } catch let refusal as SyntheticRefusal {
                    guard let answer = try recorded.answer(request) else { throw refusal }
                    return answer
                }
            }
        }
    }
}

private final class SyntheticAnalysis: Sendable {
    static let paths = [
        "/investments/performance", "/investments/allocation", "/investments/allocation/history",
        "/investments/allocation/mix", "/investments/allocation/target", "/prices/status",
        "/holdings/portfolio",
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

    private static func read<T: Decodable>(_ name: String) -> T? {
        try? Coding.decoder.decode(T.self, from: SyntheticBackend.fixture("Analysis/\(name)"))
    }

    private let everyAccount: Bool
    private let changes = Mutex<[String: JSONValue]>([:])

    init(everyAccount: Bool) { self.everyAccount = everyAccount }

    func answer(_ request: APIRequest) throws -> APIAnswer? {
        try Self.recorded[name(of: request)].map(shown)
    }

    /// What a change since the start made of an answer. Nil when none did.
    func changed(_ request: APIRequest) throws -> APIAnswer? {
        try changes.withLock { $0[name(of: request)] }.map(shown)
    }

    private func shown(_ answer: JSONValue) throws -> APIAnswer {
        guard !everyAccount, answer["groups"] != nil else { return try .synthetic(answer) }
        // Only the accounts of this household, and so only their group.
        return try .synthetic(answer.with(["groups": ["brokerage"]]))
    }

    func change(_ request: APIRequest) throws -> APIAnswer {
        guard case .json(let body) = request.body,
            let change = Self.changes.first(where: {
                $0.method == request.method && $0.path == request.path && $0.body == body
            })
        else { throw SyntheticInvestments.unrecorded(request) }
        changes.withLock { $0.merge(change.then) { $1 } }
        return try .synthetic(change.answer)
    }

    /// As the recorder writes a request: the target mix keeps its colon.
    private static let plain = CharacterSet.urlHostAllowed.union([":"])

    /// The household everybody shares has brokerage accounts only: its reads are that group's.
    private func name(of request: APIRequest) -> String {
        var query = request.query.map { ($0.name, $0.value ?? "") }
        if !everyAccount, request.path != "/prices/status",
            !query.contains(where: { $0.0 == "group" || $0.0 == "account" })
        {
            query.append(("group", "brokerage"))
        }
        let words = query.map {
            "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: Self.plain) ?? $0.1)"
        }
        return words.isEmpty
            ? request.path : "\(request.path)?\(words.sorted().joined(separator: "&"))"
    }
}
