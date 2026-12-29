import Foundation
import Synchronization

/// A loan's and a property's page, recorded by `tests/ui/server/record_loan_property.py`: each
/// answer by its request, and each change with what it left different. A change or a what-if that
/// nobody recorded is refused, so a test cannot pass on a guess.
final class SyntheticLoanProperty: Sendable {
    private struct Change: Decodable, Sendable {
        let method: String
        let path: String
        let body: JSONValue
        let status: Int
        let answer: JSONValue
        /// What is different on an account afterwards, and in the answers of the page.
        let accounts: [String: JSONValue]
        let reads: [String: JSONValue]

        /// The path with its query, as the recorder asked it.
        func answers(_ request: APIRequest) -> Bool {
            method == request.method && path == SyntheticLoanProperty.name(request)
                && body.isSameBody(as: request.body.json)
        }
    }

    private struct State {
        var accounts: [String: [String: JSONValue]] = [:]
        var reads: [String: JSONValue] = [:]
    }

    /// Read once: a test makes a household for itself, and these never change.
    private static let accounts: [JSONValue] = read("accounts") ?? []
    private static let answers: [String: JSONValue] = read("answers") ?? [:]
    private static let changes: [Change] = read("changes") ?? []

    private static func read<T: Decodable>(_ name: String) -> T? {
        try? Coding.decoder.decode(
            T.self, from: SyntheticBackend.fixture("LoanProperty/\(name)"))
    }

    /// The accounts that only the household with every kind of loan has.
    static var others: [(listed: JSONValue, detail: JSONValue)] {
        accounts.compactMap { account in
            guard let listed = account["listed"], let detail = account["detail"],
                !["assets.home", "liabilities.mortgage"].contains(detail["path"]?.stringValue)
            else { return nil }
            return (listed, detail)
        }
    }

    private let state = Mutex(State())
    let numbers: Set<String>

    init(everyLoan: Bool) {
        let others = Set(Self.others.map(\.detail.number))
        numbers = Set(Self.accounts.compactMap { $0["detail"]?.number }).filter {
            everyLoan || !others.contains($0)
        }
        // The rest of the household was recorded on another day; what the page shows belongs
        // together.
        for account in Self.accounts {
            guard let detail = account["detail"] else { continue }
            let kept = ["asset", "equity", "secured_loan_ids", "secured_by_id"]
            state.withLock { state in
                state.accounts[detail.number] = Dictionary(
                    uniqueKeysWithValues: kept.compactMap { key in
                        detail[key].map { (key, $0) }
                    })
            }
        }
    }

    /// As the recorder names a request: the path, and the query as it was asked.
    private static func name(_ request: APIRequest) -> String {
        let query = request.query.map { "\($0.name)=\($0.value ?? "")" }
        return query.isEmpty ? request.path : "\(request.path)?\(query.joined(separator: "&"))"
    }

    /// Nil when it is about another account, or nothing that was recorded.
    func change(_ request: APIRequest) throws -> APIAnswer? {
        guard let change = Self.changes.first(where: { $0.answers(request) }) else { return nil }
        if change.status < 300 {
            state.withLock { state in
                for case (let id, .object(let fields)) in change.accounts {
                    state.accounts[id, default: [:]].merge(fields) { $1 }
                }
                state.reads.merge(change.reads) { $1 }
            }
        }
        return .synthetic(try Coding.encoder.encode(change.answer), status: change.status)
    }

    /// Terms, payoff, equity and the balance chart.
    func part(_ request: APIRequest) throws -> APIAnswer? {
        guard numbers.contains(request.segment(1)) else { return nil }
        if request.method != "GET" {
            guard let answer = try change(request) else { throw Self.unrecorded(request) }
            return answer
        }
        var name = Self.name(request)
        if request.path.hasSuffix("/charts/balance") {
            // A chart of another length is answered with the one the page opens with.
            let length = request.value("history") == "3m" ? "3m" : "1y"
            name = "\(request.path)?history=\(length)"
        }
        guard let answer = state.withLock({ $0.reads[name] }) ?? Self.answers[name] else {
            throw Self.unrecorded(request)
        }
        if case .number(let status)? = answer["refused"] {
            return .synthetic(
                try Coding.encoder.encode(answer["body"] ?? .null),
                status: Int("\(status)") ?? 500)
        }
        return try .synthetic(answer)
    }

    /// An account with what the page's changes made of it.
    func account(_ account: JSONValue) -> JSONValue {
        state.withLock { state in account.with(state.accounts[account.number] ?? [:]) }
    }

    func accounts(_ request: APIRequest, _ answer: APIAnswer) throws -> APIAnswer {
        let closed = request.value("include_closed") == "true"
        let balances = request.value("include_balances") == "true"
        return try .synthetic(
            .array(
                answer.decode(JSONValue.self).elements.map(account).filter {
                    closed || $0["closed_at"] == nil || $0["closed_at"] == .null
                }.map { balances ? $0 : $0.with(["balance": nil]) }))
    }

    /// The rows of a loan or a property that a request's filters match. Nil for another account.
    private func matching(_ request: APIRequest) -> [JSONValue]? {
        guard let id = request.value("account"), numbers.contains(id),
            let recorded = Self.answers["/transactions?account=\(id)"]
        else { return nil }
        let views = Set(request.query.filter { $0.name == "status" }.compactMap(\.value))
        let words = (request.value("q") ?? "").lowercased()
        return (recorded["items"]?.elements ?? []).filter { row in
            func text(_ name: String) -> String { row[name]?.stringValue ?? "" }
            return (views.isEmpty || views.contains(text("status")))
                && (request.value("start").map { text("date") >= $0 } ?? true)
                && (request.value("end").map { text("date") <= $0 } ?? true)
                && (request.value("needs_review") != "true" || row["needs_review"] == true)
                && (words.isEmpty || text("payee").lowercased().contains(words)
                    || text("description").lowercased().contains(words))
        }
    }

    /// What the selected ones of these rows come to.
    func totals(_ request: APIRequest) throws -> APIAnswer? {
        guard request.method == "POST", let rows = matching(request) else { return nil }
        guard case .json(let body) = request.body else {
            throw SyntheticRefusal.unanswered(request)
        }
        let excluded = Set(body["excluded_ids"]?.elements.compactMap(\.stringValue) ?? [])
        let named = body["transaction_ids"]?.elements.compactMap(\.stringValue)
        let chosen = rows.filter {
            named?.contains($0.number) ?? !excluded.contains($0.number)
        }
        let amounts = chosen.filter { ($0["void"] ?? .null) == .null }.compactMap {
            $0["amount"]?.stringValue.flatMap { syntheticAmount($0) }
        }
        let total = amounts.reduce(0) { $0 + ($1 as Int) }
        return try .synthetic([
            "count": .number(Decimal(chosen.count)),
            "without_amount": .number(Decimal(chosen.count - amounts.count)),
            "totals": amounts.isEmpty
                ? [] : [["currency": "USD", "total": .string(syntheticAmount(total))]],
        ])
    }

    /// A page of the rows, narrowed to days and views. Nil for another account.
    func rows(_ request: APIRequest) throws -> APIAnswer? {
        guard request.method == "GET", var rows = matching(request) else { return nil }
        if request.value("direction") == "asc" { rows.reverse() }
        let limit = request.value("limit").flatMap { Int($0) } ?? 50
        let start =
            request.value("after").flatMap { after in
                rows.firstIndex { $0.number == after }.map { $0 + 1 }
            } ?? request.value("offset").flatMap { Int($0) } ?? 0
        let page = rows.dropFirst(start).prefix(limit)
        return try .synthetic([
            "items": .array(Array(page)), "total": .number(Decimal(rows.count)),
            "has_more": .bool(start + page.count < rows.count),
            "next_cursor": start + page.count < rows.count
                ? page.last.map { .string($0.number) } ?? nil : nil,
            "limit": .number(Decimal(limit)), "offset": .number(Decimal(start)),
            "did_you_mean": nil,
        ])
    }

    static func unrecorded(_ request: APIRequest) -> SyntheticRefusal {
        SyntheticRefusal(
            status: 501,
            sentence: "Synthetic data has no answer to \(request.method) \(name(request)) with "
                + "these values.")
    }
}

extension SyntheticBackend {
    /// Three more accounts: a line of credit with an adjustable rate, a loan without terms, and a
    /// car whose value is old. Before the Account menu's options, which then know them.
    func addLoans() {
        let others = SyntheticLoanProperty.others
        let accounts = handler(of: "/accounts")
        answer("/accounts") { request in
            guard let accounts else { throw SyntheticRefusal.unanswered(request) }
            let answer = try accounts(request)
            guard request.method == "GET" else { return answer }
            let balances = request.value("include_balances") == "true"
            let listed = others.map { balances ? $0.listed : $0.listed.with(["balance": nil]) }
            return try .synthetic(.array(answer.decode(JSONValue.self).elements + listed))
        }
        for account in others {
            answer("/accounts/\(account.detail.number)") { request in
                guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
                return try .synthetic(account.detail)
            }
        }
    }

    /// After whatever else changes an account: what it answers here is the last word.
    func answerLoanProperty(everyLoan: Bool) {
        let recorded = SyntheticLoanProperty(everyLoan: everyLoan)
        /// Puts the recorded answer before the one there is.
        func answer(
            _ path: String, _ own: @escaping @Sendable (APIRequest) throws -> APIAnswer?
        ) {
            let before = handler(of: path)
            self.answer(path) { request in
                if let answer = try own(request) { return answer }
                guard let before else { throw SyntheticRefusal.unanswered(request) }
                return try before(request)
            }
        }
        for part in ["loan-terms", "loan-terms/rates", "payoff", "equity", "charts/balance"] {
            answer("/accounts/{id}/\(part)") { try recorded.part($0) }
        }
        for part in ["value-changes", "dispose", "reconcile"] {
            answer("/accounts/{id}/\(part)") { try recorded.part($0) }
        }
        answer("/transactions") { try recorded.rows($0) }
        answer("/transactions/selection/totals") { try recorded.totals($0) }

        let accounts = handler(of: "/accounts")
        answer("/accounts") { request in
            guard request.method == "GET", let accounts else { return nil }
            return try recorded.accounts(request, accounts(request))
        }
        for number in recorded.numbers {
            // The Account menu's options answer for every account, these too.
            guard let known = handler(of: "/accounts/{id}") else { continue }
            self.answer("/accounts/\(number)") { request in
                if request.method == "GET" {
                    return try .synthetic(
                        recorded.account(known(request).decode(JSONValue.self)))
                }
                return try recorded.change(request) ?? known(request)
            }
        }
    }
}

extension JSONValue {
    /// The same request: an amount may be written with other zeros, as the server takes it.
    fileprivate func isSameBody(as other: JSONValue) -> Bool {
        switch (self, other) {
        case (.object(let one), .object(let two)):
            Set(one.keys) == Set(two.keys)
                && one.allSatisfy { key, value in two[key].map(value.isSameBody) == true }
        case (.string(let one), .string(let two)):
            one == two || (Money(one) != nil && Money(one) == Money(two))
        default: self == other
        }
    }
}

extension APIRequest.Body? {
    fileprivate var json: JSONValue {
        if case .json(let value)? = self { value } else { .null }
    }
}
