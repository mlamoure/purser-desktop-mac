import Foundation

/// The schedules of Bills & income, recorded by `tests/ui/server/record_bills.py`. They can be
/// read and not changed.
extension SyntheticBackend {
    func answerBills() {
        answer("/schedules") { request in
            guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
            let asked = Set(request.query.filter { $0.name == "status" }.map(\.value))
            let all = try Self.list("Bills/schedules")
            return try .synthetic(
                .array(all.filter { asked.isEmpty || asked.contains($0["status"]?.text ?? "") }))
        }
        answer("/schedules/{id}") { request in
            guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
            let id = request.path.split(separator: "/").last.map(String.init)
            let all = try Self.list("Bills/occurrences")
            guard let found = all.first(where: { $0["id"]?.text == id }) else {
                throw SyntheticRefusal(status: 404, sentence: "There is no such schedule.")
            }
            return try .synthetic(found)
        }
        answer("/suggestions/counts", fixture: "Bills/suggestions")
        answer("/schedules/match-preview") { _ in
            .synthetic(try Self.fixture("Bills/match-preview"))
        }
    }

    private static func list(_ name: String) throws -> [JSONValue] {
        let value = try Coding.decoder.decode(JSONValue.self, from: fixture(name))
        if case .array(let items) = value { return items }
        return []
    }
}

extension JSONValue {
    fileprivate var text: String? { if case .string(let text) = self { text } else { nil } }
}
