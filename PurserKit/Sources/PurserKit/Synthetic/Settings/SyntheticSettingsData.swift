import Foundation
import Synchronization

/// The synthetic server's connections, categories, rules and symbols, which Settings shows and
/// changes. The answers were recorded by `tests/ui/server/record_settings_data.py`; a change stays
/// until the app quits.
final class SyntheticSettingsData: Sendable {
    struct State {
        var connections: [JSONValue] = []
        var inventory: [JSONValue] = []
        var discovered: [String: [JSONValue]] = [:]
        var accounts: [JSONValue] = []
        var categories: [JSONValue] = []
        /// The categories made here, which no transaction uses.
        var unused: Set<String> = []
        var rules: [JSONValue] = []
        var links: [String: [JSONValue]] = [:]
        var symbols: [JSONValue] = []
        var made = 0

        mutating func newID() -> String {
            made += 1
            let digits = String(made)
            return "00000000-0000-4000-9000-" + String(repeating: "0", count: 12 - digits.count)
                + digits
        }
    }

    /// Who is signed in, and every write.
    private let settings: SyntheticSettings
    private let state: Mutex<State>

    init(_ settings: SyntheticSettings) throws {
        self.settings = settings
        // The same household as the other pages', which a server of its own gave other ids.
        let base = try Self.list("accounts")
        var recorded = try Self.list("Settings/map-accounts")
        let banks = ["assets.joint_checking", "assets.everyday_checking"].map { path in
            recorded.first { $0.text("path") == path }?.text("connection_id") ?? ""
        }
        var ids = Dictionary(
            uniqueKeysWithValues: zip(
                banks,
                [
                    try Self.list("connections").first?.text("id") ?? "",
                    try Self.list("Accounts/connections-used").last?.text("id") ?? "",
                ]))
        for account in base {
            let same = recorded.first { $0.text("path") == account.text("path") }
            if let old = same?.text("id") { ids[old] = account.text("id") }
        }
        func read(_ name: String) throws -> [JSONValue] {
            var text = String(
                decoding: try SyntheticBackend.fixture("Settings/\(name)"), as: UTF8.self)
            for (old, new) in ids { text = text.replacing(old, with: new) }
            return try Coding.decoder.decode(JSONValue.self, from: Data(text.utf8)).elements
        }
        let known = Set(ids.values)
        var state = State()
        state.connections = try read("connections").filter { known.contains($0.text("id") ?? "") }
        state.inventory = try read("inventory").filter {
            known.contains($0.text("connection_id") ?? "")
        }
        for (connection, found) in zip(state.connections, try read("discovered")) {
            state.discovered[connection.text("id") ?? ""] = found.elements
        }
        recorded = try read("map-accounts")
        state.accounts = recorded.filter { known.contains($0.text("id") ?? "") }
        state.categories = try Self.list("categories")
        state.rules = try read("rules")
        if let made = state.rules.first(where: { ($0.number("applied_count") ?? 0) > 0 }) {
            state.links[made.text("id") ?? ""] = try Self.list("Settings/rule-links")
        }
        state.symbols = try Self.list("Settings/price-symbols")
        self.state = Mutex(state)
    }

    // MARK: Help

    static func value(_ fixture: String) throws -> JSONValue {
        try Coding.decoder.decode(JSONValue.self, from: SyntheticBackend.fixture(fixture))
    }

    static func list(_ fixture: String) throws -> [JSONValue] { try value(fixture).elements }

    /// A refusal as it was recorded.
    static func refusal(_ name: String) throws -> SyntheticRefusal {
        let answer = try value("Settings/\(name)")
        return SyntheticRefusal(
            status: answer.number("status") ?? 422,
            sentence: answer["answer"]?.text("detail") ?? "")
    }

    private func with<T>(_ change: (inout State) throws -> T) rethrows -> T {
        try state.withLock { try change(&$0) }
    }

    /// Answers a write, which is kept.
    private func write<T>(
        _ request: APIRequest, forAdministrators: Bool = false,
        _ change: (inout State, JSONValue) throws -> T
    ) throws -> T {
        if forAdministrators { try administrators() }
        settings.with { $0.writes.append(request) }
        return try with { try change(&$0, request.json) }
    }

    private func administrators() throws {
        guard settings.person == .member else { return }
        throw SyntheticRefusal(status: 403, sentence: "token lacks the 'admin' scope")
    }

    private static func missing(_ what: String) -> SyntheticRefusal {
        SyntheticRefusal(status: 404, sentence: "\(what) not found")
    }

    // MARK: Connections

    /// The connections with what this household's banks reported. `earlier` counts the syncs.
    func connections(_ request: APIRequest, _ earlier: () throws -> APIAnswer) throws -> APIAnswer {
        if request.method == "POST" {
            return try write(request, forAdministrators: true) { state, body in
                guard let token = body.text("setup_token"), Data(base64Encoded: token) != nil
                else { throw try Self.refusal("setup-token-refused") }
                let new = (state.connections.last ?? [:]).with([
                    "id": .string(state.newID()), "status": "active", "last_fetch_at": .null,
                    "last_errors": .array([]), "last_issues": .array([]), "fetches_today": 0,
                    "next_fetch_at": .null, "backfill_complete": false,
                ])
                state.connections.append(new)
                return try .synthetic(new)
            }
        }
        let counted = try earlier().decode(JSONValue.self).elements
        return try with { state in
            try .synthetic(
                .array(
                    state.connections.map { connection in
                        let id = connection.text("id")
                        guard let count = counted.first(where: { $0.text("id") == id }) else {
                            return connection
                        }
                        return connection.with([
                            "fetches_today": count["fetches_today"] ?? 0,
                            "next_fetch_at": count["next_fetch_at"] ?? .null,
                        ])
                    }))
        }
    }

    func inventory(_: APIRequest) throws -> APIAnswer {
        try with { try .synthetic(.array($0.inventory)) }
    }

    func discovered(_ request: APIRequest) throws -> APIAnswer {
        try administrators()
        return try with { try .synthetic(.array($0.discovered[request.segment(1)] ?? [])) }
    }

    /// The accounts a bank account can be mapped to.
    func accounts(_: APIRequest) throws -> APIAnswer {
        try with { try .synthetic(.array($0.accounts)) }
    }

    func ignore(_ request: APIRequest) throws -> APIAnswer {
        try write(request, forAdministrators: true) { state, body in
            state.change(body.text("external_id"), in: request.segment(1)) { _ in
                ["ignored": body["ignored"] ?? false]
            }
            return try .synthetic(body)
        }
    }

    func map(_ request: APIRequest) throws -> APIAnswer {
        try write(request, forAdministrators: true) { state, body in
            let connection = request.segment(1)
            let id: String
            if let new = body["create"] {
                guard !state.accounts.contains(where: { $0.text("path") == new.text("path") })
                else {
                    throw SyntheticRefusal(
                        status: 422,
                        sentence: "account path '\(new.text("path") ?? "")' already exists")
                }
                id = state.newID()
                let made = (state.accounts.last ?? [:]).with([
                    "id": .string(id), "name": new["name"] ?? "", "path": new["path"] ?? "",
                    "type": new["type"] ?? "", "connection_id": .string(connection),
                    "proposed_feed_start": .null, "feed_start": .null,
                ])
                state.accounts.append(made)
            } else {
                id = body.text("account_id") ?? ""
            }
            guard let place = state.accounts.firstIndex(where: { $0.text("id") == id }) else {
                throw Self.missing("account")
            }
            state.accounts[place] = state.accounts[place].with([
                "connection_id": .string(connection)
            ])
            let account = state.accounts[place]
            state.change(body.text("external_id"), in: connection) { found in
                [
                    "mapped_account_id": .string(id), "mapped_account_name": account["name"] ?? "",
                    "mapped_account_path": account["path"] ?? "", "proposal": .null,
                    "account": account["path"] ?? "", "connected": true,
                    "ledger_balance": found["balance"] ?? .null, "drift": .null,
                    "drift_basis": "pending_inclusive", "drift_basis_learned": "pending_inclusive",
                ]
            }
            return try .synthetic(
                Self.value("Settings/mapped").with([
                    "account_id": .string(id), "path": account["path"] ?? "",
                ]))
        }
    }

    func remove(_ request: APIRequest) throws -> APIAnswer {
        try write(request, forAdministrators: true) { state, _ in
            let id = request.segment(1)
            guard let place = state.connections.firstIndex(where: { $0.text("id") == id }) else {
                throw Self.missing("connection")
            }
            state.connections[place] = state.connections[place].with(["status": "disabled"])
            state.inventory.removeAll { $0.text("connection_id") == id }
            state.discovered[id] = nil
            let fed = state.accounts.indices.filter {
                state.accounts[$0].text("connection_id") == id
            }
            for place in fed {
                state.accounts[place] = state.accounts[place].with(["connection_id": .null])
            }
            return try .synthetic([
                "unmapped_accounts": .array(fed.map { state.accounts[$0]["path"] ?? "" })
            ])
        }
    }

    /// An account's own answers, with the basis its balance is compared on.
    func account(_ request: APIRequest, _ earlier: (APIRequest) throws -> APIAnswer) throws
        -> APIAnswer
    {
        guard request.method == "PATCH", let basis = request.json["drift_basis_override"] else {
            return try earlier(request)
        }
        return try write(request, forAdministrators: true) { state, _ in
            let id = request.segment(1)
            for (connection, found) in state.discovered {
                state.discovered[connection] = found.map { account in
                    guard account.text("mapped_account_id") == id else { return account }
                    let learned = account["drift_basis_learned"] ?? .null
                    return account.with([
                        "drift_basis": basis == .null ? learned : basis,
                        "drift_basis_pinned": .bool(basis != .null),
                    ])
                }
            }
            return try .synthetic(state.accounts.first { $0.text("id") == id } ?? .null)
        }
    }

    /// Fetches of older history and of a range, as recorded.
    func fetch(_ request: APIRequest, _ fixture: String) throws -> APIAnswer {
        try write(request) { _, _ in try .synthetic(Self.value("Settings/\(fixture)")) }
    }

    // MARK: Categories

    func categories(_ request: APIRequest) throws -> APIAnswer {
        guard request.method == "POST" else {
            return try with { try .synthetic(.array($0.categories)) }
        }
        return try write(request) { state, body in
            guard
                let parent = state.categories.first(where: {
                    $0["id"] == body["parent_id"]
                })?.text("path"), let name = body.text("name")
            else { throw Self.missing("parent") }
            let slug = String(name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "_" })
            let path = "\(parent).\(slug)"
            guard !state.categories.contains(where: { $0.text("path") == path }) else {
                throw SyntheticRefusal(
                    status: 422, sentence: "account path '\(path)' already exists")
            }
            let id = state.newID()
            let made = try Self.value("Settings/category-added").with([
                "id": .string(id), "name": .string(name), "path": .string(path),
                "parent_id": body["parent_id"] ?? .null, "type": body["type"] ?? .null,
                "description": body["description"] ?? .null,
            ])
            state.categories.append(made)
            state.unused.insert(id)
            return try .synthetic(made)
        }
    }

    func category(_ request: APIRequest) throws -> APIAnswer {
        try write(request) { state, body in
            let id = request.segment(1)
            guard let place = state.categories.firstIndex(where: { $0.text("id") == id }) else {
                throw Self.missing("category")
            }
            let path = state.categories[place].text("path") ?? ""
            if request.method == "DELETE" {
                if state.categories.contains(where: {
                    $0.text("path")?.hasPrefix(path + ".") == true
                }) {
                    throw SyntheticRefusal(
                        status: 422, sentence: "\(path) has child categories")
                }
                guard state.unused.contains(id) else {
                    let recorded = try Self.refusal("category-in-use")
                    throw SyntheticRefusal(
                        status: recorded.status,
                        sentence: recorded.sentence.replacing("expenses.food.groceries", with: path)
                    )
                }
                state.categories.remove(at: place)
                return .synthetic(Data(), status: 204)
            }
            guard request.method == "PATCH", case .object(var changes) = body else {
                throw SyntheticRefusal.unanswered(request)
            }
            if changes["description"] == "" { changes["description"] = .null }
            state.categories[place] = state.categories[place].with(changes)
            return try .synthetic(state.categories[place])
        }
    }

    // MARK: Rules

    /// This household's rules after those another page has.
    func rules(_ earlier: () throws -> APIAnswer) throws -> APIAnswer {
        let others = try earlier().decode(JSONValue.self).elements
        return try with { state in
            let own = Set(state.rules.compactMap { $0.text("predicate") })
            return try .synthetic(
                .array(others.filter { !own.contains($0.text("predicate") ?? "") } + state.rules))
        }
    }

    /// Nil for a rule that is another page's.
    func changeRule(_ request: APIRequest) throws -> APIAnswer? {
        let id = request.segment(1)
        guard with({ state in state.rules.contains { $0.text("id") == id } }) else { return nil }
        return try write(request) { state, body in
            let place = state.rules.firstIndex { $0.text("id") == id } ?? 0
            let rule = state.rules[place]
            var changes: [String: JSONValue] = [:]
            if request.segment(2) == "state" {
                let new = body["state"] ?? "active"
                if rule.text("type") == "transfer_link", new == "active",
                    rule.text("state") == "draft"
                {
                    try Self.confirm("rule-would-link", body)
                    changes["applied_count"] = body["confirm_links"]
                }
                changes["state"] = new
            } else if request.method == "PATCH" {
                if rule.text("state") == "active", body["amount_exact"] == .null,
                    rule["amount_exact"] != .null
                {
                    try Self.confirm("rule-change-would-link", body)
                }
                for key in ["pair_account_a", "pair_account_b", "amount_exact", "effective_from"] {
                    changes[key] = body[key]
                }
                changes["own_window_days"] = body["window_days"]
            } else {
                throw SyntheticRefusal.unanswered(request)
            }
            state.rules[place] = rule.with(changes)
            return try .synthetic(state.rules[place])
        }
    }

    /// Refuses with the count, until the count comes back.
    private static func confirm(_ recorded: String, _ body: JSONValue) throws {
        let refusal = try refusal(recorded)
        guard let count = body.number("confirm_links"),
            count == LinkConfirmation.count(in: refusal.sentence)
        else { throw refusal }
    }

    func links(_ request: APIRequest) throws -> APIAnswer {
        try with { try .synthetic(.array($0.links[request.segment(1)] ?? [])) }
    }

    func unlink(_ request: APIRequest) throws -> APIAnswer {
        try write(request) { state, _ in
            let id = request.segment(1)
            for rule in state.links.keys {
                state.links[rule]?.removeAll {
                    $0.text("transaction_id") == id || $0.text("merge_id") == id
                }
            }
            return .synthetic(Data(), status: 204)
        }
    }

    // MARK: Prices

    /// A key that starts with `bad` is one the provider refuses.
    func test(_ request: APIRequest) throws -> APIAnswer {
        try write(request, forAdministrators: true) { _, body in
            let isBad = body.text("api_key")?.hasPrefix("bad") == true
            return try .synthetic(
                Self.value("Settings/price-key-\(isBad ? "refused" : "accepted")").with([
                    "provider": body["provider"] ?? "tiingo"
                ]))
        }
    }

    func symbols(_: APIRequest) throws -> APIAnswer {
        try with { try .synthetic(.array($0.symbols)) }
    }

    func symbol(_ request: APIRequest) throws -> APIAnswer {
        try write(request) { state, body in
            let name = request.segment(2)
            let place = state.symbols.firstIndex { $0.text("symbol") == name }
            let isDefault =
                request.method == "DELETE"
                || (body["kind"] == nil && !body.flag("skip_providers")
                    && body["aliases"] == .object([:]))
            let old = place.map { state.symbols.remove(at: $0) }
            let new = (old ?? ["symbol": .string(name), "kind": "security"]).with([
                "skip_providers": .bool(body.flag("skip_providers")),
                "aliases": body["aliases"] ?? .object([:]),
                "kind": body["kind"] ?? old?["kind"] ?? "security",
            ])
            if !isDefault {
                state.symbols.append(new)
                state.symbols.sort { ($0.text("symbol") ?? "") < ($1.text("symbol") ?? "") }
            }
            return try .synthetic(new)
        }
    }

    func dropCloses(_ request: APIRequest) throws -> APIAnswer {
        try write(request, forAdministrators: true) { _, _ in
            try .synthetic(
                Self.value("Settings/price-closes-dropped").with([
                    "symbol": .string(request.segment(2))
                ]))
        }
    }

    /// Something only an administrator asks for, answered as it was recorded.
    func recorded(_ request: APIRequest, _ fixture: String) throws -> APIAnswer {
        try write(request, forAdministrators: true) { _, _ in
            try .synthetic(Self.value("Settings/\(fixture)"))
        }
    }
}

extension SyntheticSettingsData.State {
    /// Changes a bank account both where its balance is and in the inventory, which know different
    /// things of it.
    mutating func change(
        _ external: String?, in connection: String, _ changes: (JSONValue) -> [String: JSONValue]
    ) {
        func changed(_ account: JSONValue) -> JSONValue {
            guard account.text("external_id") == external else { return account }
            return account.with(changes(account).filter { account[$0.key] != nil })
        }
        discovered[connection] = discovered[connection]?.map(changed)
        inventory = inventory.map { one in
            guard one.text("connection_id") == connection else { return one }
            return one.with([
                "logins": .array(
                    one.list("logins").map { login in
                        login.with(["accounts": .array(login.list("accounts").map(changed))])
                    })
            ])
        }
    }
}
