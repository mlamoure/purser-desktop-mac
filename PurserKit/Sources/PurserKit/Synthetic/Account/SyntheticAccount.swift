import Foundation
import Synchronization

extension SyntheticBackend {
    /// What the account page reads and writes beside the register: `Fixtures/Account`, recorded by
    /// `tests/ui/server/record_account.py`.
    func answerAccount() -> SyntheticAccount {
        let account = SyntheticAccount()
        answer("/accounts/{id}") { try account.detail($0) }
        answer("/accounts/{id}/charts/balance") { [register] request in
            try account.chart(request) ?? register.balanceChart(request)
        }
        answer("/transactions") { [register] request in
            try account.page(request) ?? register.page(request)
        }
        answer("/transactions/selection/totals") { [register] request in
            try account.totals(request) ?? register.totals(request)
        }
        answer("/transactions/{id}") { [register] request in
            try account.transaction(request) ?? register.transaction(request)
        }
        answer("/transactions/{id}/history") { try account.history($0) }
        answer("/transactions/{id}/cleared") { try account.mark($0) }
        answer("/merges") { request in
            guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
            return try .synthetic(.array([]))
        }
        answer("/schedules/{id}/occurrences/{date}/certainty") { request in
            guard request.method == "PATCH" else { throw SyntheticRefusal.unanswered(request) }
            return try .synthetic([:])
        }
        return account
    }
}

/// The accounts' own pages, and the register of the one account with a bank feed: it has a row in
/// every state, where the other accounts' rows are only many.
final class SyntheticAccount: Sendable {
    private let details: [String: JSONValue]
    private let histories: JSONValue
    private let refusal: String
    private let misspelled: String
    /// The account whose rows are recorded.
    private let accountID: String
    private let rows: Mutex<[JSONValue]>
    /// The rows of the Upcoming view: which day is ahead is the server's to say.
    private let upcoming: Set<String>

    /// Read once: a test makes a household for itself, and these never change.
    private static let recorded = ["details", "history", "marks", "rows"].reduce(
        into: [String: JSONValue]()
    ) { files, name in
        // The files are part of the package, and a test reads each of them.
        guard let data = try? SyntheticBackend.fixture("Account/\(name)"),
            let value = try? Coding.decoder.decode(JSONValue.self, from: data)
        else { preconditionFailure("unreadable fixture Account/\(name).json") }
        files[name] = value
    }

    init() {
        let files = Self.recorded
        let accounts = files["details"]?.elements ?? []
        accountID = accounts.first?["id"]?.stringValue ?? ""
        details = Dictionary(
            accounts.map { ($0["id"]?.stringValue ?? "", $0) }, uniquingKeysWith: { $1 })
        histories = files["history"] ?? nil
        refusal = files["marks"]?["refusal"]?["detail"]?.stringValue ?? ""
        let rows = files["rows"]
        self.rows = Mutex(rows?["items"]?.elements ?? [])
        upcoming = Set(rows?["lists"]?["upcoming"]?.elements.compactMap(\.stringValue) ?? [])
        misspelled = rows?["misspelled"]?["did_you_mean"]?.stringValue ?? ""
    }

    func detail(_ request: APIRequest) throws -> APIAnswer {
        guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
        guard let detail = details[request.segment(1)] else {
            throw SyntheticRefusal(status: 404, sentence: "No such account.")
        }
        return try .synthetic(detail)
    }

    /// Nil when the request is about another account.
    func chart(_ request: APIRequest) throws -> APIAnswer? {
        guard request.method == "GET", request.segment(1) == accountID else { return nil }
        // Two lengths are recorded: the one a page opens with, and a year.
        let days = request.first("forecast") == "365" ? "365" : "30"
        let charts = try Coding.decoder.decode(
            [String: JSONValue].self, from: SyntheticBackend.fixture("Account/chart"))
        guard let chart = charts[days] else { throw SyntheticRefusal.unanswered(request) }
        return try .synthetic(chart)
    }

    // MARK: Rows

    /// Nil when the request is about another account.
    func page(_ request: APIRequest) throws -> APIAnswer? {
        guard request.method == "GET", request.first("account") == accountID else { return nil }
        let found = try selected(request)
        let isUsual =
            (request.first("sort") ?? "date") == "date" && request.first("direction") != "asc"
        let limit = request.first("limit").flatMap { Int($0) } ?? 50
        var start = request.first("offset").flatMap { Int($0) } ?? 0
        if let after = request.first("after") {
            guard isUsual, let place = found.firstIndex(where: { $0.id == after }) else {
                throw SyntheticRefusal(status: 422, sentence: "after is not a row of this list.")
            }
            start = place + 1
        }
        let page = found.dropFirst(start).prefix(limit)
        let more = start + page.count < found.count
        let isWord = request.first("q")?.lowercased() == "cofee"
        return try .synthetic([
            "items": .array(Array(page)),
            "total": request.first("after") == nil ? .number(Decimal(found.count)) : nil,
            "has_more": .bool(more),
            "next_cursor": more && isUsual ? page.last.map { .string($0.id) } ?? nil : nil,
            "limit": .number(Decimal(limit)), "offset": .number(Decimal(start)),
            "did_you_mean": isWord ? .string(misspelled) : nil,
        ])
    }

    func totals(_ request: APIRequest) throws -> APIAnswer? {
        guard request.first("account") == accountID else { return nil }
        guard request.method == "POST", case .json(let body) = request.body else {
            throw SyntheticRefusal.unanswered(request)
        }
        let excluded = Set(body["excluded_ids"]?.elements.compactMap(\.stringValue) ?? [])
        var chosen: [JSONValue]
        if case .array(let ids)? = body["transaction_ids"] {
            chosen = rows.withLock { rows in rows.filter { ids.contains(.string($0.id)) } }
        } else {
            chosen = try selected(request).filter { !excluded.contains($0.id) }
        }
        let count = chosen.count
        chosen.removeAll { $0["void"].isPresent }
        let total = chosen.compactMap { $0["amount"]?.stringValue.flatMap { syntheticAmount($0) } }
            .reduce(0) { $0 + ($1 as Int) }
        return try .synthetic([
            "count": .number(Decimal(count)),
            "without_amount": .number(Decimal(count - chosen.count)),
            "totals": chosen.isEmpty
                ? [] : [["currency": "USD", "total": .string(syntheticAmount(total))]],
        ])
    }

    func transaction(_ request: APIRequest) throws -> APIAnswer? {
        guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
        let id = request.segment(1)
        guard let row = rows.withLock({ rows in rows.first { $0.id == id } }) else { return nil }
        return try .synthetic(row.on(accountID))
    }

    func history(_ request: APIRequest) throws -> APIAnswer {
        guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
        let id = request.segment(1)
        // A row without a recorded one has a bank row's.
        let bank = rows.withLock { rows in
            rows.first { $0["origin"] == "import" && histories[$0.id] != nil }?.id
        }
        guard let history = histories[id] ?? bank.flatMap({ histories[$0] }) else {
            throw SyntheticRefusal(status: 404, sentence: "No such transaction.")
        }
        return try .synthetic(history)
    }

    /// Marks a posted row, and refuses any other in the server's words.
    func mark(_ request: APIRequest) throws -> APIAnswer {
        guard request.method == "PUT", case .json(let body) = request.body else {
            throw SyntheticRefusal.unanswered(request)
        }
        let id = request.segment(1)
        let isCleared = body["cleared"] == true
        return try rows.withLock { rows in
            guard let place = rows.firstIndex(where: { $0.id == id }) else {
                throw SyntheticRefusal(status: 404, sentence: "No such transaction.")
            }
            guard !isCleared || rows[place]["status"] == "posted" else {
                throw SyntheticRefusal(status: 422, sentence: refusal)
            }
            rows[place] = rows[place].with([
                "clearing_status": isCleared ? "cleared" : "not_cleared",
                "clearing_marked": .bool(isCleared),
            ])
            return try .synthetic(rows[place])
        }
    }

    /// Puts in rows as a change left them, each under the row named with it, and takes rows out.
    func change(_ changed: [(row: JSONValue, after: String?)], gone: [String]) {
        rows.withLock { rows in
            rows.removeAll { gone.contains($0.id) }
            for (row, after) in changed {
                if let place = rows.firstIndex(where: { $0.id == row.id }) {
                    rows[place] = row
                } else {
                    let above = rows.firstIndex { $0.id == after }
                    rows.insert(row, at: above.map { $0 + 1 } ?? 0)
                }
            }
        }
    }

    // MARK: Filters and order

    private func selected(_ request: APIRequest) throws -> [JSONValue] {
        let views = Set(request.query.filter { $0.name == "status" }.compactMap(\.value))
        let words = (request.first("q") ?? "").lowercased().split(separator: " ")
        guard words.allSatisfy({ !$0.contains(":") }) else {
            throw SyntheticRefusal(
                status: 501, sentence: "Synthetic data does not filter by search operators.")
        }
        var found = rows.withLock { $0 }.filter { row in
            func text(_ name: String) -> String { row[name]?.stringValue ?? "" }
            let isAhead = upcoming.contains(row.id) || text("status") == "expected"
            let isInView =
                views.contains(text("status")) || (views.contains("upcoming") && isAhead)
                || (views.contains("unmatched")
                    && ["not_cleared", "pending"].contains(text("clearing_status")))
            let said = ["payee", "description", "memo"].map(text).joined(separator: " ")
                .lowercased()
            return isInView
                && (request.first("include_voided") == "true" || !row["void"].isPresent)
                && (request.first("needs_review") != "true" || row["needs_review"] == true)
                && (request.first("start").map { text("date") >= $0 } ?? true)
                && (request.first("end").map { text("date") <= $0 } ?? true)
                && words.allSatisfy { said.contains($0) }
        }
        let isDown = request.first("direction") != "asc"
        /// Rows without a value come last in either direction.
        func sort<Key: Comparable>(_ key: (JSONValue) -> Key?) {
            let keyed = found.enumerated().map { (key($0.element), $0.offset, $0.element) }
            let with = keyed.filter { $0.0 != nil }.sorted { a, b in
                guard let left = a.0, let right = b.0, left != right else { return a.1 < b.1 }
                return isDown ? left > right : left < right
            }
            found = (with + keyed.filter { $0.0 == nil }).map(\.2)
        }
        switch request.first("sort") ?? "date" {
        case "amount": sort { $0["amount"]?.stringValue.flatMap { syntheticAmount($0) as Int? } }
        case "payee": sort { $0["payee"]?.stringValue?.lowercased() }
        case "category": sort { $0["category_path"]?.stringValue }
        case "cleared":
            sort { row in
                ["not_cleared", "pending", "cleared"].firstIndex {
                    row["clearing_status"]?.stringValue == $0
                }
            }
        default: if !isDown { found.reverse() }
        }
        return found
    }
}

extension JSONValue {
    fileprivate var id: String { self["id"]?.stringValue ?? "" }
}

extension JSONValue? {
    /// Neither missing nor null.
    fileprivate var isPresent: Bool { self != nil && self != .some(.null) }
}

extension JSONValue {
    /// The row by itself, with the one posting an account's page asks about.
    func on(_ account: String) -> JSONValue {
        let posting: JSONValue = [
            "account_id": .string(account), "account_path": self["account_path"] ?? nil,
        ]
        return with(["postings": [posting]])
    }
}

extension APIRequest {
    /// The first value of a query item.
    fileprivate func first(_ name: String) -> String? { query.first { $0.name == name }?.value }
}
