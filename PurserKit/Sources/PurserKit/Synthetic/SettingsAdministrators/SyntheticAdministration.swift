import Foundation
import Synchronization

/// The synthetic server's side of the Users and Security panes. Its answers were recorded by
/// `tests/ui/server/record_settings_administrators.py`; the codes and the key are made up here.
///
/// The recorded moments move with the clock, so that a code that works still works and the log's
/// last week has entries in it.
final class SyntheticAdministration: Sendable {
    private struct State {
        var users: [JSONValue]?
        var hasSecret = false
        var keySaved = JSONValue.null
        var entries: [JSONValue]?
        var codes = 0
    }

    private let state = Mutex(State())

    // MARK: People

    func users(_ request: APIRequest) throws -> APIAnswer {
        let known = try state.withLock { try Self.users(in: &$0) }
        switch request.method {
        case "GET": return try .synthetic(.array(known))
        case "POST":
            guard case .json(let body) = request.body, let email = body["email"]?.stringValue
            else { throw SyntheticRefusal.unanswered(request) }
            guard email.contains("@") else { return try Self.refusal("email-refused") }
            if known.contains(where: { $0["email"]?.stringValue == email.lowercased() }) {
                return try Self.refusal("email-taken")
            }
            let ends = Self.stamp(.now.addingTimeInterval(86_400))
            let id = Self.id(known.count)
            let user = try Self.value("users").elements.last!.with([
                "id": id, "email": .string(email), "role": body["role"] ?? "member",
                "created_at": Self.stamp(.now), "password_reset_expires_at": ends,
            ])
            let code = state.withLock { state in
                state.users = known + [user]
                return Self.nextCode(&state)
            }
            let created = try Self.value("created").with([
                "id": id, "email": .string(email), "role": body["role"] ?? "member",
                "created_at": Self.stamp(.now), "expires_at": ends, "reset_code": code,
                "reset_url": Self.codeAddress,
            ])
            return .synthetic(try Coding.encoder.encode(created), status: 201)
        default: throw SyntheticRefusal.unanswered(request)
        }
    }

    func resetPassword(_ request: APIRequest) throws -> APIAnswer {
        let ends = Self.stamp(.now.addingTimeInterval(86_400))
        try change(request, method: "POST", ["password_reset_expires_at": ends])
        let issued = try Self.value("reset").with([
            "expires_at": ends, "reset_url": Self.codeAddress,
            "reset_code": state.withLock { Self.nextCode(&$0) },
        ])
        return .synthetic(try Coding.encoder.encode(issued), status: 201)
    }

    func unlink(_ request: APIRequest) throws -> APIAnswer {
        try .synthetic(
            change(request, method: "DELETE", ["has_oidc": false, "oidc_issuer": nil]))
    }

    @discardableResult
    private func change(
        _ request: APIRequest, method: String, _ changes: [String: JSONValue]
    ) throws -> JSONValue {
        let id = request.path.split(separator: "/").dropFirst().first.map(String.init)
        return try state.withLock { state in
            var users = try Self.users(in: &state)
            guard request.method == method,
                let place = users.firstIndex(where: { $0["id"]?.stringValue == id })
            else { throw SyntheticRefusal(status: 404, sentence: "user not found") }
            users[place] = users[place].with(changes)
            state.users = users
            return users[place]
        }
    }

    private static func users(in state: inout State) throws -> [JSONValue] {
        if let users = state.users { return users }
        let users = try value("users").elements.map { user in
            guard case .string = user["password_reset_expires_at"] else { return user }
            let isExpired = user["email"] == "casey@example.com"
            return user.with([
                "password_reset_expires_at": stamp(
                    .now.addingTimeInterval(isExpired ? -86_400 : 72_000))
            ])
        }
        state.users = users
        return users
    }

    private static let codeAddress: JSONValue = "https://purser.example.com/reset-password"

    /// In the server's form, and different each time.
    private static func nextCode(_ state: inout State) -> JSONValue {
        state.codes += 1
        let letters = Array("ABCDEFGHJKMNPQRSTVWXYZ")
        let last = String(repeating: letters[state.codes % letters.count], count: 4)
        return .string("CODE-TEST-ONLY-\(last)")
    }

    // MARK: Settings

    /// The settings are the other panes' too, which hold them. Here is what only these two change.
    func config(
        _ request: APIRequest, _ settings: SyntheticBackend.Handler
    ) throws -> APIAnswer {
        var request = request
        if case .json(.object(var changes)) = request.body {
            for limit in SessionLimit.allCases {
                if case .number(let value)? = changes[limit.rawValue],
                    limit.value("\(value)") == nil
                {
                    return try Self.refusal("limit-refused")
                }
            }
            if changes.removeValue(forKey: "oidc_client_secret") != nil {
                state.withLock { $0.hasSecret = true }
            }
            request = .json(request.method, request.path, .object(changes))
        }
        let answer = try settings(request)
        guard answer.status == 200 else { return answer }
        let config = try answer.decode(JSONValue.self)
        guard let values = config["values"], let encryption = config["encryption"] else {
            return answer
        }
        let (hasSecret, keySaved) = state.withLock { ($0.hasSecret, $0.keySaved) }
        let isEnabled =
            hasSecret && values["oidc_issuer"]?.stringValue != nil
            && values["oidc_client_id"]?.stringValue != nil
        return try .synthetic(
            config.with([
                "values": values.with(["oidc_enabled": .bool(isEnabled)]),
                "oidc_client_secret_set": .bool(hasSecret),
                "encryption": encryption.with(["key_acknowledged_at": keySaved]),
            ]))
    }

    func key(_ config: APIAnswer) throws -> APIAnswer {
        guard state.withLock({ $0.keySaved }) == .null else {
            throw SyntheticRefusal(status: 410, sentence: "encryption key already acknowledged")
        }
        // In the form of a real one: 32 bytes in base 64.
        let key = Data("made up for Purser's own tests  ".utf8).base64EncodedString()
        let encryption = try config.decode(JSONValue.self)["encryption"]
        return try .synthetic([
            "key": .string(key), "fingerprint": encryption?["key_fingerprint"] ?? "",
            "acknowledged": false,
        ])
    }

    func acknowledge(_ request: APIRequest) throws -> APIAnswer {
        state.withLock { $0.keySaved = Self.stamp(.now) }
        return try .synthetic(["status": "acknowledged"])
    }

    /// Behind a proxy that Purser does not trust yet, which has the most to say.
    func network(_ recorded: APIAnswer) throws -> APIAnswer {
        guard recorded.status == 200 else { return recorded }
        return try .synthetic(
            recorded.decode(JSONValue.self).with([
                "reach": "reverse_proxy", "port_reach": "this_machine",
                "public_url": "https://purser.example.com",
                "mcp_url": "https://purser.example.com/mcp", "public_url_is_local": false,
                "via_proxy": true, "forwarded_trusted": false, "proxy_address": "172.18.0.5",
                "bind_address": "127.0.0.1",
            ]))
    }

    // MARK: The audit log

    func activity(_ request: APIRequest) throws -> APIAnswer {
        let found = try entries(request)
        let start = request["cursor"].flatMap(Int.init) ?? 0
        let size = request["limit"].flatMap(Int.init) ?? 50
        let page = Array(found.dropFirst(start).prefix(size))
        let next = start + size
        return try .synthetic([
            "items": .array(page), "until": Self.stamp(.now),
            "next_cursor": next < found.count ? .string("\(next)") : .null,
        ])
    }

    func options(_ request: APIRequest) throws -> APIAnswer {
        let entries = try state.withLock { try Self.entries(in: &$0) }
        return try .synthetic(
            Self.value("options").with(["retained_since": entries.last?["at"] ?? .null]))
    }

    /// The log's own list, of which the Overview asks for the newest change.
    func newest(_ request: APIRequest) throws -> APIAnswer {
        let all = try state.withLock { try Self.entries(in: &$0) }
        let found = all.filter {
            request["kind"] == nil || $0["kind"]?.stringValue == request["kind"]
        }
        let size = request["limit"].flatMap(Int.init) ?? 100
        return try .synthetic(["items": .array(Array(found.prefix(size))), "next_cursor": nil])
    }

    func export(_ request: APIRequest) throws -> APIAnswer {
        let found = try entries(request)
        if request["format"] == "csv" {
            func text(_ value: JSONValue?) -> String { value?.stringValue ?? "" }
            func list(_ value: JSONValue?) -> String {
                (value?.elements ?? []).compactMap(\.stringValue).joined(separator: " ")
            }
            let lines = try found.map { entry in
                let evidence = String(decoding: try Coding.encoder.encode(entry), as: UTF8.self)
                    .replacing("\"", with: "\"\"")
                let (who, privacy) = (entry["identity"], entry["privacy"])
                return [
                    text(entry["id"]), text(entry["at"]), text(who?["name"]),
                    text(who?["integration_id"]), text(entry["outcome"]), text(entry["action"]),
                    list(privacy?["requested"]), list(privacy?["identifiable"]),
                    "\"\(evidence)\"",
                ].joined(separator: ",")
            }
            let header =
                "event_id,at_utc,integrator,integration_id,outcome,action,privacy_requested,"
                + "identifiable,evidence_json"
            let file = ([header] + lines).joined(separator: "\r\n") + "\r\n"
            return APIAnswer(status: 200, body: Data(file.utf8), contentType: "text/csv")
        }
        return try .synthetic(["items": .array(found)])
    }

    /// The entries a filter finds, by the server's rules.
    private func entries(_ request: APIRequest) throws -> [JSONValue] {
        let all = try state.withLock { try Self.entries(in: &$0) }
        let names = try Self.value("options")["accounts"]?.elements ?? []
        let account = names.first { $0["id"]?.stringValue == request["account_id"] }
        let path = try account.map { account in
            let known = try Self.fixture("accounts").first { $0["name"] == account["name"] }
            return known?["path"] ?? .null
        }
        func moment(_ name: String) throws -> Date? {
            try request[name].map { try Timestamps().decode($0) }
        }
        let (since, until) = (try moment("since"), try moment("until"))
        return try all.filter { entry in
            let at = try Timestamps().decode(entry["at"]?.stringValue ?? "")
            let sharing = entry["sharing"]
            func isAny(_ key: String, in value: JSONValue?) -> Bool {
                value?[key]?.elements.isEmpty == false
            }
            return Self.isIn(request["view"] ?? "sharing", entry)
                && since.map { at >= $0 } ?? true && until.map { at <= $0 } ?? true
                && request["outcome"].map { entry["outcome"]?.stringValue == $0 } ?? true
                && request["request_id"].map { entry["request_id"]?.stringValue == $0 } ?? true
                && request["integration_id"].map {
                    entry["identity"]?["integration_id"]?.stringValue == $0
                } ?? true
                && request["data_type"].map {
                    sharing?["data_types"]?.elements.contains(.string($0)) == true
                } ?? true
                && path.map { sharing?["accounts"]?.elements.contains($0) == true } ?? true
                && (request["extra"] != "true" || isAny("extra_fields", in: entry))
                && request["privacy"].map { isAny($0, in: entry["privacy"]) } ?? true
        }
    }

    private static func isIn(_ view: String, _ entry: JSONValue) -> Bool {
        let subject = entry["entity_type"]?.stringValue ?? ""
        let isAccess = ["auth", "api_token", "user", "config"].contains(subject)
        let isChange = entry["kind"] == "change"
        return switch view {
        case "sharing":
            entry["identity"]?["kind"] == "api" && !isChange && !isAccess && subject != "audit"
        case "changes": isChange && !isAccess
        case "access": isAccess
        default: true
        }
    }

    /// Newest first, two hours between one request and the one before it.
    private static func entries(in state: inout State) throws -> [JSONValue] {
        if let entries = state.entries { return entries }
        var requests: [JSONValue] = []
        let start = Date.now.addingTimeInterval(-600)
        let entries = try value("activity").elements.enumerated().map { place, entry in
            let request = entry["request_id"].flatMap { $0 == .null ? nil : $0 }
            let key = request ?? .string("alone \(place)")
            if !requests.contains(key) { requests.append(key) }
            let order = requests.firstIndex(of: key) ?? 0
            let at = start.addingTimeInterval(-Double(order) * 7_200 - Double(place) / 1_000)
            return (at, entry.with(["at": stamp(at)]))
        }
        let sorted = entries.sorted { $0.0 > $1.0 }.map(\.1)
        state.entries = sorted
        return sorted
    }

    // MARK: Fixtures

    private static func value(_ name: String) throws -> JSONValue {
        try Coding.decoder.decode(
            JSONValue.self, from: SyntheticBackend.fixture("SettingsAdministrators/\(name)"))
    }

    private static func fixture(_ name: String) throws -> [JSONValue] {
        try Coding.decoder.decode(JSONValue.self, from: SyntheticBackend.fixture(name)).elements
    }

    /// A refusal as the server gave it.
    private static func refusal(_ name: String) throws -> APIAnswer {
        let recorded = try value(name)
        guard case .number(let status)? = recorded["status"] else {
            throw SyntheticRefusal(status: 500, sentence: "\(name).json has no status.")
        }
        return .synthetic(
            try Coding.encoder.encode(recorded["answer"] ?? .null),
            status: NSDecimalNumber(decimal: status).intValue)
    }

    private static func stamp(_ moment: Date) -> JSONValue { .string(Timestamps().encode(moment)) }

    private static func id(_ place: Int) -> JSONValue {
        let digits = String(place)
        return .string(
            "00000000-0000-4000-8000-" + String(repeating: "0", count: 12 - digits.count) + digits)
    }
}

extension SyntheticBackend {
    /// After `answerSettings`, whose settings these panes show and change too.
    func answerSettingsAdministrators() {
        guard let config = handler(of: "/config"), let network = handler(of: "/config/network")
        else { preconditionFailure("the settings are answered first") }
        let server = SyntheticAdministration()
        answer("/users") { try server.users($0) }
        answer("/users/{id}/password-reset") { try server.resetPassword($0) }
        answer("/users/{id}/oidc") { try server.unlink($0) }
        answer("/config") { try server.config($0, config) }
        answer("/config/network") { try server.network(network($0)) }
        answer("/auth/encryption-key") { _ in try server.key(config(.get("/config"))) }
        answer("/auth/encryption-key/ack") { try server.acknowledge($0) }
        answer("/audit") { try server.newest($0) }
        answer("/audit/options") { try server.options($0) }
        answer("/audit/activity") { try server.activity($0) }
        answer("/audit/export") { try server.export($0) }
    }
}
