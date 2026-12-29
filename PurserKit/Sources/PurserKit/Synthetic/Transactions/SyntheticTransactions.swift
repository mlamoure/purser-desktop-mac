import Foundation

extension SyntheticBackend {
    /// What Transactions and Go To… read and write beside the register: `Fixtures/Transactions`,
    /// recorded by `tests/ui/server/record_transactions.py`.
    func answerTransactions() {
        answer("/holdings", fixture: "Transactions/holdings")
        answer("/categorize/status", fixture: "Transactions/status")
        let one = handler(of: "/transactions/{id}")
        answer("/transactions/selection") { request in
            guard request.method == "GET", let one else {
                throw SyntheticRefusal.unanswered(request)
            }
            let ids = request.query.filter { $0.name == "id" }.compactMap(\.value)
            guard (1...50).contains(ids.count) else {
                throw SyntheticRefusal(status: 422, sentence: "Name 1 to 50 transactions.")
            }
            return try .synthetic(
                .array(
                    ids.map { id in
                        try one(.get("/transactions/\(id)")).decode(JSONValue.self)
                    }))
        }
        answer("/transactions/categorize") { [register] in try register.categorize($0) }
        answer("/categorize/ask") { [register] in try register.ask($0) }
    }
}

extension SyntheticRegister {
    /// Changes rows of the ledger as the server does: a row the bank does not have is refused.
    func categorize(_ request: APIRequest) throws -> APIAnswer {
        guard request.method == "POST", case .json(let body) = request.body else {
            throw SyntheticRefusal.unanswered(request)
        }
        let recorded = try Self.recorded("categorize")
        let all = body["category"] ?? nil
        let wanted: [(String, String)] =
            if let rows = body["rows"]?.elements {
                rows.map {
                    ($0["transaction_id"]?.stringValue ?? "", $0["category"]?.stringValue ?? "")
                }
            } else {
                (body["transaction_ids"]?.elements ?? []).map {
                    ($0.stringValue ?? "", all.stringValue ?? "")
                }
            }
        guard (1...500).contains(wanted.count) else {
            throw SyntheticRefusal(status: 422, sentence: "Name 1 to 500 transactions.")
        }
        // The preview's first row changes, its second is refused; `again` finds nothing to change.
        let isPreview = body["dry_run"] == true
        let kinds = recorded[isPreview ? "preview" : "applied"]?["results"]?.elements ?? []
        let same = recorded["again"]?["results"]?.elements.first ?? nil
        guard kinds.count == 2 else { throw SyntheticRefusal.unanswered(request) }
        let results = wanted.map { id, category -> JSONValue in
            let row = transaction(id)
            let kind =
                row?["status"] != "posted"
                ? kinds[1] : row?["category_path"] == .string(category) ? same : kinds[0]
            var result = kind.with(["transaction_id": .string(id)])
            if kind == kinds[0] {
                result = result.with([
                    "category": .string(category), "id": isPreview ? nil : .string(id),
                ])
            }
            return result
        }
        if !isPreview {
            let changed = Dictionary(
                zip(wanted, results).filter { $0.1["result"] == "changed" }.map(\.0),
                uniquingKeysWith: { $1 })
            recategorize(changed)
        }
        return try .synthetic(
            (recorded["applied"] ?? nil).with([
                "dry_run": .bool(isPreview), "results": .array(results),
            ]))
    }

    /// The recorded answers in turn. The AI itself is never asked.
    func ask(_ request: APIRequest) throws -> APIAnswer {
        guard request.method == "POST", case .json(let body) = request.body else {
            throw SyntheticRefusal.unanswered(request)
        }
        let recorded = try Self.recorded("ask")
        let kinds = recorded["results"]?.elements ?? []
        guard let skipped = kinds.first else { throw SyntheticRefusal.unanswered(request) }
        // The last one is a provider that failed.
        let answered = Array(kinds.dropFirst().dropLast())
        var place = 0
        var changed: [String: String] = [:]
        let results = (body["transaction_ids"]?.elements ?? []).map { id -> JSONValue in
            let row = id.stringValue.flatMap { transaction($0) }
            guard let row, row["status"] == "posted", !answered.isEmpty else {
                return skipped.with(["transaction_id": id])
            }
            var result = answered[place % answered.count].with(["transaction_id": id])
            place += 1
            let own = row["category_path"] ?? nil
            if result["outcome"] == "changed" {
                changed[id.stringValue ?? ""] = result["new_category"]?.stringValue
                result = result.with(["old_category": own, "current_id": id])
            } else {
                result = result.with(["category": own])
            }
            return result
        }
        recategorize(changed)
        let counts = Dictionary(grouping: results) { $0["outcome"]?.stringValue ?? "" }
            .mapValues { JSONValue.number(Decimal($0.count)) }
        return try .synthetic(
            recorded.with([
                "asked": .number(Decimal(place)), "counts": .object(counts),
                "provider_error": nil, "results": .array(results),
            ]))
    }

    private func recategorize(_ categories: [String: String]) {
        if categories.isEmpty { return }
        change { rows in
            for index in rows.indices {
                if let category = categories[rows[index].id] { rows[index].category = category }
            }
        }
    }

    private static func recorded(_ name: String) throws -> JSONValue {
        try Coding.decoder.decode(
            JSONValue.self, from: SyntheticBackend.fixture("Transactions/\(name)"))
    }
}
