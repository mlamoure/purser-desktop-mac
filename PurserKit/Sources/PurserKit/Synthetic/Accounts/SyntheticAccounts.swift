import Foundation
import Synchronization

/// The synthetic server's side of the Accounts page: hidden and closed accounts, new ones, and
/// syncs. The answers were recorded by `tests/ui/server/record_accounts.py`.
///
/// Every start goes the same way. The first sync brings rows, the second nothing, the third fails
/// for one of the two connections, and after it the day's requests are used.
final class SyntheticAccounts: Sendable {
    private struct State {
        var added: [JSONValue] = []
        var syncs = 0
    }

    private let state = Mutex(State())
    private let register: SyntheticRegister

    init(register: SyntheticRegister) { self.register = register }

    // MARK: Accounts

    func accounts(_ request: APIRequest) throws -> APIAnswer {
        if request.method == "POST" { return try create(request) }
        let listed = try list(try register.accounts(request))
        let others = try list("Accounts/hidden-and-closed").filter { account in
            isSet(account["hidden_at"]) && request["include_hidden"] == "true"
                || isSet(account["closed_at"]) && request["include_closed"] == "true"
        }
        let all = listed + others + state.withLock(\.added)
        if request["include_balances"] == "true" { return try .synthetic(.array(all)) }
        return try .synthetic(.array(all.map { $0.with(["balance": nil]) }))
    }

    private func create(_ request: APIRequest) throws -> APIAnswer {
        guard case .json(let body) = request.body, let type = body["type"]?.stringValue else {
            throw SyntheticRefusal.unanswered(request)
        }
        let isAsset = type == "property"
        var account = try value(isAsset ? "Accounts/created-asset" : "Accounts/created-account")
        // The app always sends one.
        guard let path = body["path"]?.stringValue else {
            throw SyntheticRefusal.unanswered(request)
        }
        let taken = try list(try register.accounts(.get("/accounts")))
        let answer = state.withLock { state -> JSONValue? in
            if (taken + state.added).contains(where: { $0["path"]?.stringValue == path }) {
                return nil
            }
            let digits = String(state.added.count + 1)
            let id = "00000000-0000-4000-8000-" + String(repeating: "0", count: 12 - digits.count)
            account = account.with([
                "id": .string(id + digits), "path": .string(path), "type": .string(type),
                "name": body["name"] ?? "", "currency": body["currency"] ?? "USD",
                "balance": "0.0000",
            ])
            if isAsset, let asset = account["asset"] {
                account = account.with([
                    "asset": asset.with([
                        "kind": body["asset_kind"] ?? "other",
                        "acquired_on": body["acquired_on"] ?? .null,
                        "description": body["asset_description"] ?? .null,
                    ])
                ])
            }
            state.added.append(account)
            return account
        }
        guard let answer else {
            // In the server's words: "account path 'assets.example_car' already exists".
            let detail = try value("Accounts/path-taken")["answer"]?["detail"]?.stringValue ?? ""
            throw SyntheticRefusal(
                status: 422, sentence: detail.replacing("assets.example_car", with: path))
        }
        return .synthetic(try Coding.encoder.encode(answer), status: 201)
    }

    func valueChange(_ request: APIRequest) throws -> APIAnswer {
        let id = request.path.split(separator: "/").dropFirst().first.map(String.init)
        guard request.method == "POST", case .json(let body) = request.body,
            let amount = body["amount"]
        else { throw SyntheticRefusal.unanswered(request) }
        let isKnown = state.withLock { state in
            guard let place = state.added.firstIndex(where: { $0["id"]?.stringValue == id }) else {
                return false
            }
            state.added[place] = state.added[place].with(["balance": amount])
            return true
        }
        guard isKnown, let id else { throw SyntheticRefusal.unanswered(request) }
        let answer = try value("Accounts/created-price").with([
            "account_id": .string(id), "amount": amount, "as_of": body["as_of"] ?? .null,
        ])
        return .synthetic(try Coding.encoder.encode(answer), status: 201)
    }

    // MARK: Syncs

    /// The account a bank feeds, with the connection that feeds it.
    private func fed() throws -> (account: JSONValue, connection: JSONValue) {
        let accounts = try list("accounts")
        guard let account = accounts.first(where: { isSet($0["connection_id"]) }),
            let id = account["id"], let connection = account["connection_id"]
        else { throw SyntheticRefusal(status: 500, sentence: "No synthetic account has a bank.") }
        return (id, connection)
    }

    func connections(_ request: APIRequest) throws -> APIAnswer {
        guard request.method == "GET", let own = try list("connections").first else {
            throw SyntheticRefusal.unanswered(request)
        }
        let used = try list("Accounts/connections-used")
        let isUsed = state.withLock { $0.syncs >= 3 }
        let next: JSONValue =
            isUsed
            ? .string(Date.now.addingTimeInterval(3 * 3_600).formatted(.iso8601)) : .null
        let both = zip(used, [own["id"], used.last?["id"]]).map { connection, id in
            connection.with([
                "id": id ?? .null, "last_fetch_at": own["last_fetch_at"] ?? .null,
                "created_at": own["created_at"] ?? .null, "next_fetch_at": next,
                "fetches_today": isUsed ? 24 : 0,
            ])
        }
        return try .synthetic(.array(both))
    }

    func syncAll(_ request: APIRequest) throws -> APIAnswer {
        guard request.method == "POST" else { throw SyntheticRefusal.unanswered(request) }
        return try .synthetic(.array(try nextSync()))
    }

    func syncOne(_ request: APIRequest) throws -> APIAnswer {
        let id = request.path.split(separator: "/").dropFirst().first.map(String.init)
        guard request.method == "POST",
            let entry = try nextSync().first(where: { $0["connection_id"]?.stringValue == id })
        else { throw SyntheticRefusal(status: 404, sentence: "No such connection.") }
        return try .synthetic(entry)
    }

    private func nextSync() throws -> [JSONValue] {
        let count = state.withLock { state in
            state.syncs += 1
            return state.syncs
        }
        let name = count == 1 ? "sync-rows" : count == 2 ? "sync-nothing" : "sync-partly"
        let (account, connection) = try fed()
        return try list("Accounts/\(name)").enumerated().map { place, entry in
            guard place == 0 else { return entry }
            let accounts = entry["accounts"]?.elements.map { $0.with(["account_id": account]) }
            return entry.with([
                "connection_id": connection, "accounts": .array(accounts ?? []),
            ])
        }
    }

    // MARK: Files

    private func isSet(_ value: JSONValue?) -> Bool { value.map { $0 != .null } ?? false }

    private func value(_ fixture: String) throws -> JSONValue {
        try Coding.decoder.decode(JSONValue.self, from: SyntheticBackend.fixture(fixture))
    }

    private func list(_ fixture: String) throws -> [JSONValue] { try value(fixture).elements }

    private func list(_ answer: APIAnswer) throws -> [JSONValue] {
        try answer.decode(JSONValue.self).elements
    }
}

extension SyntheticBackend {
    func answerAccounts() {
        let accounts = SyntheticAccounts(register: register)
        answer("/accounts") { try accounts.accounts($0) }
        answer("/accounts/{id}/value-changes") { try accounts.valueChange($0) }
        answer("/connections") { try accounts.connections($0) }
        answer("/connections/{id}/sync") { try accounts.syncOne($0) }
        answer("/connections/sync") { try accounts.syncAll($0) }
    }
}
