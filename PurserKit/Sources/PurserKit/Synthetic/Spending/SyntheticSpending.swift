import Foundation

// What Spending reads, recorded with `tests/ui/server/record_spending.py`: the answers to its
// requests for some periods, each by its request.

extension SyntheticBackend {
    func answerSpending() {
        // The Overview's chart compares with no period before, and has an answer of its own.
        let overview = handler(of: "/charts/spending")
        answer("/charts/spending") { request in
            guard request.query.contains(where: { $0.name == "limit" && $0.value == "200" })
            else {
                guard let overview else { throw SyntheticRefusal.unanswered(request) }
                return try overview(request)
            }
            return try Self.recordedSpending(request)
        }
        answer("/spending/summary") { try Self.recordedSpending($0) }
    }

    /// A household that never spent anything.
    func answerNoSpending() {
        answer("/spending/summary") { _ in
            try .synthetic([
                "groups": [], "grand_total": "0", "group_count": 0, "truncated": false,
            ])
        }
    }

    private static func recordedSpending(_ request: APIRequest) throws -> APIAnswer {
        let query = request.query.map { "\($0.name)=\($0.value ?? "")" }.sorted()
        let name = "\(request.path)?\(query.joined(separator: "&"))"
        let answers = try Coding.decoder.decode(
            JSONValue.self, from: fixture("Spending/answers"))
        guard request.method == "GET", let answer = answers[name] else {
            throw SyntheticRefusal(
                status: 501, sentence: "Synthetic data has no spending for these days.")
        }
        return try .synthetic(answer)
    }
}
