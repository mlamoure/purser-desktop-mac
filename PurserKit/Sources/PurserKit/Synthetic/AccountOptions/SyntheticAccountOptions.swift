import Foundation
import Synchronization

/// The synthetic server's side of the Account menu. The lists, refusals and the values that a kind
/// sets were recorded by `tests/ui/server/record_account_options.py`. The sums are worked out here
/// as the server does, because a person may tick anything, and a test holds them against the
/// recorded answers.
final class SyntheticAccountOptions: Sendable {
    typealias Handler = SyntheticBackend.Handler

    struct State {
        /// What was changed on an account, by its number.
        var changes: [String: [String: JSONValue]] = [:]
        /// What was cleared by a reconcile, and what that added to the cleared balance.
        var cleared: [String: Set<String>] = [:]
        var clearedSum: [String: Money] = [:]
        /// Split entries and bank rows that a merge took.
        var merged: Set<String> = []
        var isStarted = false
    }

    let state = Mutex(State())
    let earlier: @Sendable (String) -> Handler
    let account: SyntheticAccount
    let today: LedgerDay

    /// Read once: a test makes a household for itself, and these never change.
    private static let files = [
        "cash", "cycle", "endings", "kinds", "merges", "reconcile", "settings", "starting",
    ].reduce(into: [String: JSONValue]()) { files, name in
        // The files are part of the package, and a test reads each of them.
        guard let data = try? SyntheticBackend.fixture("AccountOptions/\(name)"),
            let value = try? Coding.decoder.decode(JSONValue.self, from: data)
        else { preconditionFailure("unreadable fixture AccountOptions/\(name).json") }
        files[name] = value
    }

    static func recorded(_ name: String) -> JSONValue { files[name] ?? .null }

    init(
        account: SyntheticAccount, today: LedgerDay,
        earlier: @escaping @Sendable (String) -> Handler
    ) {
        self.account = account
        self.today = today
        self.earlier = earlier
    }

    // MARK: Accounts

    func accounts(_ request: APIRequest) throws -> APIAnswer {
        let answer = try earlier("/accounts")(request)
        let changes = state.withLock(\.changes)
        guard request.method == "GET", !changes.isEmpty else { return answer }
        let hidden = request.value("include_hidden") == "true"
        let closed = request.value("include_closed") == "true"
        func isListed(_ account: JSONValue) -> Bool {
            (hidden || !isSet(account["hidden_at"])) && (closed || !isSet(account["closed_at"]))
        }
        let listed = try answer.decode(JSONValue.self).elements
        let ids = Set(listed.map(\.number))
        // One that was hidden or closed before, and is not any more.
        let back = try everyAccount().filter {
            changes[$0.number] != nil && !ids.contains($0.number)
        }
        let balances = request.value("include_balances") == "true"
        return try .synthetic(
            .array(
                (listed + back).map { account in
                    let account = account.with(changes[account.number] ?? [:])
                    return balances ? account : account.with(["balance": nil])
                }.filter(isListed)))
    }

    private func everyAccount() throws -> [JSONValue] {
        try earlier("/accounts")(
            .get(
                "/accounts",
                query: [
                    ("include_hidden", "true"), ("include_closed", "true"),
                    ("include_balances", "true"),
                ])
        ).decode(JSONValue.self).elements
    }

    /// An account as its own page reads it.
    func read(_ id: String) throws -> JSONValue {
        let known: JSONValue
        do {
            known = try earlier("/accounts/\(id)")(.get("/accounts/\(id)"))
                .decode(JSONValue.self)
        } catch let refusal as SyntheticRefusal {
            // Hidden and closed accounts are in the list only.
            guard let listed = try everyAccount().first(where: { $0.number == id }) else {
                throw refusal
            }
            known = listed
        }
        // The two were recorded from two servers, which numbered the asset of the loan differently.
        let listed = try everyAccount().first { $0.number == id }
        return known.with(["secured_by_id": listed?["secured_by_id"] ?? .null])
            .with(state.withLock { $0.changes[id] ?? [:] })
    }

    func detail(_ request: APIRequest) throws -> APIAnswer {
        let id = request.segment(1)
        guard request.method == "PATCH" else {
            guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
            return try .synthetic(read(id))
        }
        guard case .object(let body) = request.json else {
            throw SyntheticRefusal.unanswered(request)
        }
        // The settings of a connection show it too.
        if body["drift_basis_override"] != nil {
            _ = try earlier("/accounts/\(id)")(request)
        }
        try change(id, changes(body, on: read(id), request))
        return try .synthetic(read(id))
    }

    func change(_ id: String, _ changes: [String: JSONValue]) {
        state.withLock { $0.changes[id, default: [:]].merge(changes) { $1 } }
    }

    private func changes(
        _ body: [String: JSONValue], on account: JSONValue, _ request: APIRequest
    ) throws -> [String: JSONValue] {
        var changes: [String: JSONValue] = [:]
        for (key, value) in body {
            switch key {
            case "hidden":
                changes["hidden_at"] = value == true ? .string("\(today.iso)T12:00:00Z") : .null
            case "favorite":
                changes["favorite_at"] = value == true ? .string("\(today.iso)T12:00:00Z") : .null
            case "min_balance", "credit_limit":
                changes[key] =
                    value.stringValue.flatMap(Money.init).map { .string($0.stored) }
                    ?? .null
            case "path":
                let isTaken = try everyAccount().contains {
                    $0.number != account.number && $0["path"] == value
                }
                if isTaken {
                    throw SyntheticRefusal(
                        status: 409,
                        sentence: "account path '\(value.stringValue ?? "")' already exists")
                }
                changes[key] = value
            case "holdings_source" where value == "feed" && !isSet(account["feed_provider"]):
                throw SyntheticRefusal(
                    status: 422,
                    sentence: "\(account["path"]?.stringValue ?? "") has no feed mapping, so no "
                        + "feed can take its holdings over; map a SimpleFIN account onto it first")
            case "investment_kind":
                changes[key] = value
                if case .object(let set)? = Self.recorded("kinds")[value.stringValue ?? ""] {
                    changes.merge(set) { sent, _ in sent }
                }
            case "description":
                // As the server has it: null is unchanged, and an empty text is none.
                if value != .null { changes[key] = value == "" ? .null : value }
            case "name", "type", "statement_close_day", "investment_group",
                "tax_treatment", "lot_method", "holdings_source", "balance_true_up",
                "feed_balance_is_cash", "feed_invert", "feed_start", "feed_cost_basis",
                "drift_basis_override", "secured_by_id":
                changes[key] = value
            default: throw SyntheticRefusal.unanswered(request)
            }
        }
        // What is sent wins over what the kind sets.
        for key in ["investment_group", "tax_treatment"] { body[key].map { changes[key] = $0 } }
        return changes
    }

    // MARK: Closing

    func close(_ request: APIRequest) throws -> APIAnswer {
        let id = request.segment(1)
        let account = try read(id)
        guard request.method == "POST" else { throw SyntheticRefusal.unanswered(request) }
        let refused = (Self.recorded("endings")["steps"]?.elements ?? []).first {
            $0["path"]?.stringValue == request.path && $0["answer"] != .null
        }
        if let sentence = refused?["answer"]?["detail"]?.stringValue {
            throw SyntheticRefusal(status: 422, sentence: sentence)
        }
        let balance = account["balance"]?.stringValue.flatMap(Money.init) ?? .zero
        let isValued = ["loan", "property"].contains(account["type"]?.stringValue ?? "")
        if !balance.isZero, !isValued, request.json["adjustment_category"]?.stringValue == nil {
            throw SyntheticRefusal(
                status: 422,
                sentence: "\(account["path"]?.stringValue ?? "") has a live balance of "
                    + "\(balance.stored); provide adjustment_category to post a closing balance "
                    + "adjustment")
        }
        change(id, ["closed_at": .string("\(today.iso)T12:00:00Z"), "balance": "0.0000"])
        return try .synthetic(read(id))
    }

    func reopen(_ request: APIRequest) throws -> APIAnswer {
        let id = request.segment(1)
        guard request.method == "POST" else { throw SyntheticRefusal.unanswered(request) }
        guard try isSet(read(id)["closed_at"]) else {
            throw SyntheticRefusal(
                status: 422, sentence: "\(try read(id)["path"]?.stringValue ?? "") is not closed")
        }
        change(id, ["closed_at": .null])
        return try .synthetic(read(id))
    }

    // MARK: Starting balance

    func start(_ request: APIRequest) throws -> APIAnswer {
        let body = request.json
        let steps = Self.recorded("starting").elements
        guard request.method == "POST", steps.first?["path"]?.stringValue == request.path else {
            throw SyntheticRefusal.unanswered(request)
        }
        // The recorded ones: none yet, set, there already, and counted anew.
        let isStarted = state.withLock(\.isStarted)
        let isDry = body["dry_run"] == true
        let step = !isStarted ? (isDry ? 0 : 1) : body["reset"] == true ? 3 : 2
        if !isDry { state.withLock { $0.isStarted = true } }
        return try .synthetic(steps[step]["answer"] ?? .null)
    }

    func cycle(_ request: APIRequest) throws -> APIAnswer {
        guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
        let account = try read(request.segment(1))
        // The review household's card has too few payments for a suggestion.
        return try .synthetic(
            (Self.recorded("cycle")["card"] ?? .null).with([
                "account": account["path"] ?? .null,
                "statement_close_day": account["statement_close_day"] ?? .null,
            ]))
    }

    func isSet(_ value: JSONValue?) -> Bool { value != nil && value != .null }
}

extension Money {
    /// With the server's four places.
    var stored: String {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        let places = parts.count == 2 ? String(parts[1]) : ""
        return "\(parts[0])." + places.padding(toLength: 4, withPad: "0", startingAt: 0)
    }
}

extension JSONValue {
    /// An account's own number.
    var number: String { self["id"]?.stringValue ?? "" }
}
