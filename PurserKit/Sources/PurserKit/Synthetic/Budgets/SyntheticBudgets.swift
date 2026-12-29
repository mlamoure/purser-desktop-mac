import Foundation

/// The budgets, recorded by `tests/ui/server/record_budgets.py`. They can be read and not changed:
/// their figures are the server's to work out.
extension SyntheticBackend {
    func answerBudgets() {
        answer("/budgets") { request in
            let all = try Self.budgets("budgets", request)
            guard case .array(let budgets) = all else { return try .synthetic(all) }
            let archived = request.query.contains {
                $0.name == "include_archived" && $0.value == "true"
            }
            return try .synthetic(
                .array(budgets.filter { archived || $0["archived_at"] == .null }))
        }
        answer("/budgets/{id}") { request in
            let id = Self.budget(in: request)
            guard let found = try Self.budgets("details", request)[id] else {
                throw SyntheticRefusal(status: 404, sentence: "There is no such budget.")
            }
            return try .synthetic(found)
        }
        // Without a period they are the Overview's and the chart's own recordings.
        for (path, name) in [("status", "status"), ("charts/actual", "charts")] {
            let others = handler(of: "/budgets/any/\(path)")
            answer("/budgets/{id}/\(path)") { request in
                guard let period = request.query.first(where: { $0.name == "period" })?.value else {
                    guard let others else { throw SyntheticRefusal.unanswered(request) }
                    return try others(request)
                }
                let recorded = try Self.budgets(name, request)
                guard let found = recorded["\(Self.budget(in: request))/\(period)"] else {
                    throw SyntheticRefusal(
                        status: 404, sentence: "Synthetic data has no budget figures for \(period)."
                    )
                }
                return try .synthetic(found)
            }
        }
        answer("/budgets/suggest") { request in
            let months = request.query.first { $0.name == "lookback_months" }?.value ?? "12"
            return try .synthetic(try Self.budgets("suggestions", request)[months] ?? .null)
        }
    }

    private static func budget(in request: APIRequest) -> String {
        request.path.split(separator: "/").dropFirst().first.map(String.init) ?? ""
    }

    private static func budgets(_ name: String, _ request: APIRequest) throws -> JSONValue {
        guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
        return try Coding.decoder.decode(JSONValue.self, from: fixture("Budgets/\(name)"))
    }
}
