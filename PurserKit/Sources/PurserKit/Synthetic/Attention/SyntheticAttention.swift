import Foundation
import Synchronization

/// The synthetic server's Needs Attention: one item of every type, recorded from a server
/// (`tests/ui/server/attention.py`). It decides like the server: a decided card leaves its list,
/// the counts follow, and an undo brings back what the server's would.
final class SyntheticAttention: Sendable {
    /// What `PURSER_SYNTHETIC_ATTENTION` asks for, in a Debug build.
    enum Mode: String, Sendable {
        /// Nothing waits.
        case empty
        /// The first check fails.
        case failing
        /// Whatever the person decides was decided somewhere else a moment before.
        case elsewhere
    }

    struct State {
        var cards: [JSONValue] = []
        /// The decided cards by id, with what was decided.
        var decided: [String: (card: JSONValue, decision: String)] = [:]
        /// Cards by the match a confirmation made of them.
        var matches: [String: JSONValue] = [:]
        var bills: [JSONValue] = []
        var confirmed: [JSONValue] = []
        var merges: [JSONValue] = []
        var isOtherHidden = false
        var pricedOn: String?
        /// Every write, in order.
        var writes: [APIRequest] = []
        var checks = 0
    }

    /// Read once: it is long, and every test has a server of its own.
    private static let household = Result {
        try Coding.decoder.decode(
            [String: JSONValue].self, from: SyntheticBackend.fixture("Attention/household"))
    }

    let recorded: [String: JSONValue]
    let mode: Mode?
    private let paths: [String: String]
    private let state: Mutex<State>

    init(_ mode: Mode? = nil) throws {
        self.mode = mode
        let file = try Self.household.get()
        recorded = file
        var state = State()
        let kinds = [
            "sign_change", "match", "transfer_pair", "split_backing", "schedule", "split",
            "trade_rule",
        ]
        state.cards = kinds.flatMap {
            file["/suggestions?kind=\($0)&limit=25&sort=oldest"]?.elements ?? []
        }.map(Self.varied)
        state.bills = Self.varied(
            bills: (file["/matching/unmatched?direction=expected"]?.elements ?? []).filter {
                $0.text("attention") != nil
            })
        state.confirmed = file["/matching/auto-confirmed"]?.elements ?? []
        state.merges = file["/merges"]?.elements ?? []
        if mode == .empty { state = State(isOtherHidden: true, pricedOn: "") }
        paths = Dictionary(
            (file["/accounts?include_hidden=true&include_closed=true"]?.elements ?? [])
                .compactMap { account in
                    account.text("path").flatMap { path in account.text("id").map { ($0, path) } }
                }, uniquingKeysWith: { first, _ in first })
        self.state = Mutex(state)
    }

    // The recorded household has no bank feed and only changed prices. Two bills and two matches
    // are varied, so that every button has an item: one bill waits for its bank row, one is of a
    // series, and two matches have nothing against them.

    private static func varied(_ card: JSONValue) -> JSONValue {
        let label = card["draft"]?.text("label") ?? ""
        guard ["Birch Music School", "Example Consulting"].contains(label) else { return card }
        return card.with(["draft": card["draft"]?.with(["reason": nil]) ?? nil])
    }

    private static func varied(bills: [JSONValue]) -> [JSONValue] {
        let late = bills.indices.filter { bills[$0].text("attention") == "late_bill" }
        var bills = bills
        if let first = late.first { bills[first] = bills[first].with(["connected": true]) }
        if let second = late.dropFirst().first {
            bills[second] = bills[second].with([
                "one_time": false, "schedule_id": "9c9df95e-3591-4081-a59a-8320308b6085",
            ])
        }
        return bills
    }

    var writes: [APIRequest] { state.withLock { $0.writes } }

    // MARK: Reads

    func summary(_ request: APIRequest) throws -> APIAnswer {
        let account = request.value("account")
        let summary = try state.withLock { state in
            state.checks += 1
            if mode == .failing, state.checks == 1 {
                throw SyntheticRefusal(status: 503, sentence: "The server is starting.")
            }
            return try self.summary(state, account)
        }
        return try .synthetic(summary)
    }

    private func summary(_ state: State, _ account: String?) throws -> JSONValue {
        let recorded = try answer("/attention/summary")
        var counted: [String: Int] = [:]
        var counts: [String: Int] = [:]
        let types = recorded.list("types").map { type in
            let kinds = type.list("kinds").map { kind in
                kind.with([
                    "count": .count(cards(state, kind.text("kind"), account).count)
                ])
            }
            let key = type.text("key") ?? ""
            let count =
                kinds.isEmpty
                ? self.count(key, state, account)
                : kinds.reduce(0) { $0 + ($1.number("count") ?? 0) }
            let level = type.text("level") ?? ""
            let counts2 = ["problem", "decide"].contains(level) ? count : 0
            counts[level, default: 0] += count
            counted[level, default: 0] += counts2
            return type.with([
                "count": .count(count), "counted": .count(counts2), "kinds": .array(kinds),
            ])
        }
        let levels = recorded.list("levels").map { level in
            let key = level.text("key") ?? ""
            return level.with([
                "count": .count(counts[key] ?? 0), "counted": .count(counted[key] ?? 0),
            ])
        }
        return recorded.with([
            "counted": .count(counted.values.reduce(0, +)), "levels": .array(levels),
            "types": .array(types),
        ])
    }

    private func count(_ type: String, _ state: State, _ account: String?) -> Int {
        func bills(_ attention: String) -> Int {
            state.bills.filter {
                $0.text("attention") == attention
                    && (account == nil || $0.text("account_id") == account)
            }.count
        }
        func review(_ key: String) -> Int {
            (recorded["/transactions/review-summary"]?.list("accounts") ?? [])
                .filter { account == nil || $0.text("account_id") == account }
                .reduce(0) { $0 + ($1.number(key) ?? 0) }
        }
        let isEmpty = mode == .empty
        return switch type {
        case "late_bills": bills("late_bill")
        case "unmatched_entries": bills("unmatched_entry")
        case "uncategorized": isEmpty ? 0 : review("uncategorized")
        case "reconciliation_adjustments": isEmpty ? 0 : review("reconciliation_adjustments")
        case "confirmed_automatically": state.confirmed.filter { isOn($0, account) }.count
        case "split_entries": state.merges.filter { isOn($0, account) }.count
        case "uncategorized_other": state.isOtherHidden ? 0 : 1
        case "stale_prices": state.pricedOn == nil ? 1 : 0
        default: isEmpty || account != nil ? 0 : 1
        }
    }

    private func isOn(_ row: JSONValue, _ account: String?) -> Bool {
        account == nil || row.text("account_id") == account
    }

    private func cards(_ state: State, _ kind: String?, _ account: String?) -> [JSONValue] {
        state.cards.filter { card in
            guard card.text("kind") == kind else { return false }
            guard let account, let path = paths[account] else { return account == nil }
            let draft = card["draft"]
            return ["account", "from_account", "to_account", "split_account"]
                .contains { draft?.text($0) == path }
        }
    }

    func suggestions(_ request: APIRequest) throws -> APIAnswer {
        guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
        let limit = request.value("limit").flatMap { Int($0) } ?? 25
        guard (1...25).contains(limit) else {
            throw SyntheticRefusal(status: 422, sentence: "limit is 1 to 25.")
        }
        var cards = state.withLock {
            self.cards($0, request.value("kind"), request.value("account"))
        }
        switch request.value("sort") {
        case "confidence": cards = Self.sorted(cards) { $0.money("confidence")?.decimal ?? 0 }
        case "difference":
            cards = Self.sorted(cards) { $0["draft"]?.money("variance")?.decimal.magnitude ?? 0 }
        default: break
        }
        let offset = request.value("offset").flatMap { Int($0) } ?? 0
        return try .synthetic(.array(Array(cards.dropFirst(offset).prefix(limit))))
    }

    private static func sorted(_ cards: [JSONValue], by key: (JSONValue) -> Decimal) -> [JSONValue]
    {
        cards.enumerated().sorted {
            let (a, b) = (key($0.element), key($1.element))
            return a == b ? $0.offset < $1.offset : a > b
        }.map(\.element)
    }

    func suggestion(_ request: APIRequest) throws -> APIAnswer {
        let id = request.segment(1)
        let (open, decided) = state.withLock { state in
            (state.cards.first { $0.text("id") == id }, state.decided[id])
        }
        if let decided {
            return try .synthetic(decided.card.with(["status": .string(decided.decision)]))
        }
        guard let open else { throw SyntheticRefusal(status: 404, sentence: "No such suggestion.") }
        return try .synthetic(recorded["/suggestions/\(id)"] ?? open)
    }

    func unmatched(_ request: APIRequest) throws -> APIAnswer {
        try .synthetic(.array(state.withLock { $0.bills }))
    }

    func competitor(_ request: APIRequest) throws -> APIAnswer {
        let id = request.segment(2)
        guard let other = recorded["/matching/competing-proposal/\(id)"],
            state.withLock({ state in
                [id, other.text("suggestion_id")].allSatisfy { id in
                    state.cards.contains { $0.text("id") == id }
                }
            })
        else { return try .synthetic(.null) }
        return try .synthetic(other)
    }

    func list(_ list: KeyPath<State, [JSONValue]> & Sendable, _ request: APIRequest) throws
        -> APIAnswer
    {
        let account = request.value("account")
        let rows = state.withLock { state in
            state[keyPath: list].filter { isOn($0, account) }
        }
        return try .synthetic(.array(rows))
    }

    /// The holdings, with a newer price once one was recorded.
    func portfolio(_ request: APIRequest) throws -> APIAnswer {
        let portfolio = try answer("/holdings/portfolio")
        guard let day = state.withLock({ $0.pricedOn }) else { return try .synthetic(portfolio) }
        let accounts = portfolio.list("accounts").map { account in
            account.with([
                "lines": .array(
                    account.list("lines").map { line in
                        line.flag("stale_price")
                            ? line.with(["stale_price": false, "price_as_of": .string(day)]) : line
                    })
            ])
        }
        return try .synthetic(portfolio.with(["accounts": .array(accounts)]))
    }

    func answer(_ key: String) throws -> JSONValue {
        guard let answer = recorded[key] else {
            throw SyntheticRefusal(status: 404, sentence: "Nothing is recorded for \(key).")
        }
        return answer
    }

    // MARK: Writes

    /// Notes a write and changes what is there.
    func change<T>(_ request: APIRequest, _ body: (inout sending State) throws -> sending T)
        throws -> T
    {
        guard request.method != "GET" else { throw SyntheticRefusal.unanswered(request) }
        return try state.withLock { state in
            state.writes.append(request)
            return try body(&state)
        }
    }
}

extension APIRequest {
    func value(_ name: String) -> String? { query.first { $0.name == name }?.value }

    func segment(_ index: Int) -> String {
        let parts = path.split(separator: "/")
        return parts.indices.contains(index) ? String(parts[index]) : ""
    }

    /// The JSON it carries.
    var json: JSONValue {
        guard let data = try? encodedBody()?.data else { return .null }
        return (try? Coding.decoder.decode(JSONValue.self, from: data)) ?? .null
    }
}

extension JSONValue {
    static func count(_ number: Int) -> JSONValue { .number(Decimal(number)) }
}
