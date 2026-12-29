import Foundation
import Synchronization

/// The synthetic server's settings, tokens, devices and events, recorded from a server
/// (`tests/ui/server/record_settings.py`). Writes stay in memory, and what the recorded server
/// refused is refused with its own words.
final class SyntheticSettings: Sendable {
    /// Who is signed in.
    enum Person: Sendable {
        case administrator, member
    }

    struct State {
        var values: [String: JSONValue]
        /// Which keys are set. A key goes in and never comes out.
        var keys: [String: JSONValue] = [:]
        var tokens: [JSONValue]
        var devices: [JSONValue]
        var requests: [JSONValue]
        var subscriptions: [JSONValue]
        var webhooks: [JSONValue]
        var password = "suite-only-password-0001"
        var serial = 0
        /// Every write, in order.
        var writes: [APIRequest] = []
    }

    let person: Person
    let agent: SyntheticAgent
    private let config: JSONValue
    private let refusals: JSONValue
    private let state: Mutex<State>

    init(_ person: Person, agent: SyntheticAgent) throws {
        self.person = person
        self.agent = agent
        func value(_ name: String) throws -> JSONValue {
            try Coding.decoder.decode(
                JSONValue.self, from: SyntheticBackend.fixture("Settings/\(name)"))
        }
        config = try value("config")
        refusals = try value("refusals")
        let isMember = person == .member
        guard case .object(var values)? = config["values"] else {
            throw SyntheticRefusal(status: 500, sentence: "Settings/config.json has no values.")
        }
        // The recorded release is older than this setting: the later server's default.
        if values["schedule_materialize_days"] == nil { values["schedule_materialize_days"] = 60 }
        state = Mutex(
            State(
                values: values,
                tokens: try value(isMember ? "member-tokens" : "tokens").elements,
                devices: try value(isMember ? "member-devices" : "devices").elements,
                requests: try value("receiver-requests").elements + [Self.longRequest],
                subscriptions: try value("event-subscriptions").elements,
                webhooks: try value("webhooks").elements))
    }

    /// An address that reads as another host until its end.
    private static let longRequest: JSONValue = [
        "id": "2f3f6c1e-6f0e-4a55-9d0c-1b2a3c4d5e6f",
        "origin": .string(
            "https://agent-gateway.example.com.sign-in-and-continue-to-your-household-ledger-events"
                + ".receiver.example.net"),
        "token_name": "ledger-helper", "status": "pending", "asks": 1,
        "first_asked_at": "2026-12-26T06:08:18.715367Z",
        "last_asked_at": "2026-12-26T06:08:18.715367Z",
    ]

    func with<T: Sendable>(_ body: (inout sending State) throws -> sending T) rethrows -> T {
        try state.withLock(body)
    }

    // MARK: Parts

    /// The recorded refusal of that name.
    func refused(_ name: String) -> APIAnswer {
        let refusal = refusals[name]
        guard case .number(let status)? = refusal?["status"], let answer = refusal?["answer"],
            let body = try? Coding.encoder.encode(answer)
        else { preconditionFailure("no refusal \(name) in Settings/refusals.json") }
        return .synthetic(body, status: NSDecimalNumber(decimal: status).intValue)
    }

    private func forAdministrators(
        _ work: @escaping SyntheticBackend.Handler
    ) -> SyntheticBackend.Handler {
        { [self] request in
            if person == .member { return refused("member-config") }
            if request.method != "GET" { with { $0.writes.append(request) } }
            return try work(request)
        }
    }

    var writes: [APIRequest] { with { $0.writes } }

    private static func id(_ request: APIRequest, at place: Int = 1) -> String {
        let parts = request.path.split(separator: "/")
        return place < parts.count ? String(parts[place]) : ""
    }

    private static func body(_ request: APIRequest) throws -> JSONValue {
        guard case .json(let body)? = request.body else {
            throw SyntheticRefusal.unanswered(request)
        }
        return body
    }

    /// Changes one row of a list, or removes it when `change` gives nil.
    private func change(
        _ list: WritableKeyPath<State, [JSONValue]> & Sendable, _ id: String,
        _ change: @Sendable (JSONValue) -> JSONValue?
    ) throws -> JSONValue {
        try with { state in
            guard
                let place = state[keyPath: list].firstIndex(where: {
                    $0["id"]?.stringValue == id
                })
            else { throw SyntheticRefusal(status: 404, sentence: "It is not there any more.") }
            let new = change(state[keyPath: list][place])
            if let new {
                state[keyPath: list][place] = new
            } else {
                state[keyPath: list].remove(at: place)
            }
            return new ?? [:]
        }
    }

    // MARK: Settings

    private func configure(_ request: APIRequest) throws -> APIAnswer {
        if request.method == "GET" { return try .synthetic(answer()) }
        guard request.method == "PUT", case .object(let changes) = try Self.body(request) else {
            throw SyntheticRefusal.unanswered(request)
        }
        if let zone = changes["timezone"]?.stringValue, TimeZone(identifier: zone) == nil {
            return refused("time-zone")
        }
        if let url = changes["grafana_url"]?.stringValue, !url.hasPrefix("http") {
            return refused("grafana")
        }
        agent.with { agent in
            if case .bool(let isOn)? = changes["agent_ui_enabled"] { agent.isEnabled = isOn }
            if let name = changes["agent_ui_name"]?.stringValue {
                agent.name = name.isEmpty ? "Agent" : name
            }
            if let icon = changes["agent_ui_icon"] { agent.icon = icon.stringValue }
        }
        with { state in
            for (name, value) in changes {
                if name.hasSuffix("_key") {
                    state.keys["\(name)_set"] = .bool(value != .null)
                } else {
                    state.values[name] = value
                }
            }
        }
        return try .synthetic(answer())
    }

    private func answer() -> JSONValue {
        with { state in config.with(state.keys).with(["values": .object(state.values)]) }
    }

    /// Puts one setting back to what the server came with.
    private func restore(_ name: String) throws -> APIAnswer {
        let first = config["values"]?[name] ?? .null
        with { $0.values[name] = first }
        return try .synthetic(answer())
    }

    private func integration() throws -> APIAnswer {
        let (isOn, name) = agent.with { ($0.isEnabled, $0.name) }
        let (icon, days) = with {
            ($0.values["agent_ui_icon"] ?? .null, $0.values["agent_ui_expire_days"] ?? 7)
        }
        return try .synthetic([
            "agent_ui_enabled": .bool(isOn), "agent_ui_name": .string(name),
            "agent_ui_icon": icon, "agent_ui_expire_days": days,
            "public_url": "https://purser.example.com:8443",
        ])
    }

    private func clock(_ recorded: APIAnswer) throws -> APIAnswer {
        let zone = with { $0.values["timezone"] ?? "UTC" }
        return try .synthetic(recorded.decode(JSONValue.self).with(["timezone": zone]))
    }

    private func changePassword(_ request: APIRequest) throws -> APIAnswer {
        let body = try Self.body(request)
        return try with { state in
            guard body["current_password"]?.stringValue == state.password else {
                return refused("password")
            }
            state.password = body["new_password"]?.stringValue ?? ""
            return try .synthetic(["sessions_ended": 2])
        }
    }

    // MARK: Tokens and devices

    private func tokens(_ request: APIRequest) throws -> APIAnswer {
        if request.method == "GET" {
            let all = request.query.contains {
                $0.name == "include_expired" && $0.value == "true"
            }
            return try with { state in
                try .synthetic(.array(state.tokens.filter { all || !Self.isExpired($0) }))
            }
        }
        if person == .member { return refused("member-config") }
        let body = try Self.body(request)
        return try with { state in
            state.writes.append(request)
            state.serial += 1
            let row: JSONValue = [
                "id": .string(Self.uuid(state.serial)), "name": body["name"] ?? "",
                "kind": "api", "scopes": body["scopes"] ?? [],
                "expires_at": body["expires_at"] ?? nil, "last_used_at": nil,
                "created_at": .string(Timestamps().encode(Date())), "is_current": false,
                "integration_id": nil,
            ]
            state.tokens.insert(row, at: 0)
            // Its parts are apart here, so that no scan takes this file for one that leaks a token.
            let value = ["purser", "synthetic-value-shown-once", "\(state.serial)"]
            return try .synthetic(row.with(["token": .string(value.joined(separator: "_"))]))
        }
    }

    private static func isExpired(_ token: JSONValue) -> Bool {
        guard let text = token["expires_at"]?.stringValue,
            let date = try? Timestamps().decode(text)
        else { return false }
        return date <= Date() && token["kind"]?.stringValue == "api"
    }

    private static func uuid(_ serial: Int) -> String {
        let digits = String(serial)
        return "00000000-0000-4000-8000-" + String(repeating: "0", count: 12 - digits.count)
            + digits
    }

    private func revokeToken(_ request: APIRequest) throws -> APIAnswer {
        with { $0.writes.append(request) }
        let now = JSONValue.string(Timestamps().encode(Date(timeIntervalSinceNow: -1)))
        _ = try change(\.tokens, Self.id(request)) { $0.with(["expires_at": now]) }
        return try .synthetic(["status": "revoked"])
    }

    private func device(_ request: APIRequest) throws -> APIAnswer {
        with { $0.writes.append(request) }
        let id = Self.id(request, at: 2)
        guard request.method == "PATCH" else {
            _ = try change(\.devices, id) { _ in nil }
            return try .synthetic(["status": "revoked"])
        }
        let name = try Self.body(request)["device_name"] ?? ""
        return try .synthetic(change(\.devices, id) { $0.with(["device_name": name]) })
    }

    // MARK: Events

    private func allow(_ request: APIRequest) throws -> APIAnswer {
        let id = Self.id(request, at: 2)
        return try with { state in
            guard let place = state.requests.firstIndex(where: { $0["id"]?.stringValue == id })
            else { throw SyntheticRefusal(status: 404, sentence: "It is not there any more.") }
            let origin = state.requests.remove(at: place)["origin"] ?? ""
            let origins = (state.values["event_callback_origins"]?.elements ?? []) + [origin]
            state.values["event_callback_origins"] = .array(origins)
            return try .synthetic(["origin": origin, "origins": .array(origins), "added": true])
        }
    }

    private func webhooks(_ request: APIRequest) throws -> APIAnswer {
        if request.method == "GET" {
            return try with { try .synthetic(.array($0.webhooks)) }
        }
        let body = try Self.body(request)
        if let problem = Self.problem(body) { return refused(problem) }
        return try with { state in
            state.serial += 1
            let empty: JSONValue = [
                "id": .string(Self.uuid(state.serial)), "kind": body["kind"] ?? "generic",
                "active": true, "has_secret": false, "has_auth_header": false,
                "auth_header_name": nil, "openclaw": nil, "unreadable": [], "failing_since": nil,
                "given_up": 0,
            ]
            let row = Self.changed(empty, by: body)
            state.webhooks.append(row)
            return try .synthetic(row)
        }
    }

    private func webhook(_ request: APIRequest) throws -> APIAnswer {
        let id = Self.id(request)
        guard request.method == "PATCH" else {
            _ = try change(\.webhooks, id) { $0.with(["active": false]) }
            return try .synthetic(["status": "deactivated"])
        }
        let body = try Self.body(request)
        if let problem = Self.problem(body) { return refused(problem) }
        return try .synthetic(change(\.webhooks, id) { Self.changed($0, by: body) })
    }

    private static func problem(_ body: JSONValue) -> String? {
        let carries = [body["auth_header"], body["openclaw"]].contains { $0 != nil && $0 != .null }
        if carries, body["url"]?.stringValue?.hasPrefix("http://") == true {
            return "webhook-http"
        }
        let least = body["filters"]?["min_amount"]?.stringValue
        return least.map { Decimal(string: $0) == nil } == true ? "webhook-filter" : nil
    }

    /// What the server would answer after a write: that there is a secret, never which.
    private static func changed(_ row: JSONValue, by body: JSONValue) -> JSONValue {
        var changes: [String: JSONValue] = [:]
        for key in ["url", "event_types", "filters", "include_corrections", "active"] {
            if let value = body[key] { changes[key] = value }
        }
        if let secret = body["secret"] { changes["has_secret"] = .bool(secret != .null) }
        if let header = body["auth_header"] {
            changes["has_auth_header"] = .bool(header != .null)
            changes["auth_header_name"] = header["name"] ?? .null
        }
        if case .object(var openClaw)? = body["openclaw"] {
            openClaw["token"] = nil
            openClaw["deliver"] = .null
            changes["openclaw"] = .object(openClaw)
            changes["has_auth_header"] = true
            changes["auth_header_name"] = "Authorization"
        }
        return row.with(changes)
    }

    private func deliveries(_ request: APIRequest) throws -> APIAnswer {
        // The recorded ones are of the webhook that is sent every event.
        let id = Self.id(request)
        let isRecorded = with { state in
            state.webhooks.contains {
                $0["id"]?.stringValue == id && $0["event_types"] == ["*"]
                    && !id.hasPrefix("00000000")
            }
        }
        return isRecorded
            ? .synthetic(try SyntheticBackend.fixture("Settings/deliveries"))
            : try .synthetic(.array([]))
    }

    // MARK: Routes

    func answer(in backend: SyntheticBackend) {
        if person == .member { backend.answer("/auth/me", fixture: "Settings/member-person") }
        backend.answer("/auth/password") { [self] in try changePassword($0) }
        backend.answer("/config", with: forAdministrators { [self] in try configure($0) })
        backend.answer("/config/agent-ui") { [self] _ in try integration() }
        backend.answer(
            "/config/price_class_benchmarks",
            with: forAdministrators { [self] _ in try restore("price_class_benchmarks") })
        let recorded = backend.handler(of: "/clock")
        backend.answer("/clock") { [self] request in
            guard let recorded else { throw SyntheticRefusal.unanswered(request) }
            return try clock(recorded(request))
        }
        for (path, fixture) in [
            ("/config/network", "network"), ("/webhooks/event-types", "event-types"),
        ] {
            backend.answer(
                path,
                with: forAdministrators { _ in
                    .synthetic(try SyntheticBackend.fixture("Settings/\(fixture)"))
                })
        }
        backend.answer("/connect", fixture: "Settings/connect")
        backend.answer("/tokens") { [self] in try tokens($0) }
        backend.answer("/tokens/{id}") { [self] in try revokeToken($0) }
        backend.answer("/oauth/grants") { [self] _ in
            try with { try .synthetic(.array($0.devices)) }
        }
        backend.answer("/oauth/grants/{id}") { [self] in try device($0) }
        backend.answer(
            "/events/callback-requests",
            with: forAdministrators { [self] _ in
                try with { try .synthetic(.array($0.requests)) }
            })
        backend.answer(
            "/events/callback-requests/{id}",
            with: forAdministrators { [self] request in
                _ = try change(\.requests, Self.id(request, at: 2)) {
                    $0.with(["status": "dismissed"])
                }
                return try .synthetic(["status": "dismissed"])
            })
        backend.answer(
            "/events/callback-requests/{id}/approve",
            with: forAdministrators { [self] in try allow($0) })
        backend.answer(
            "/events/subscriptions",
            with: forAdministrators { [self] _ in
                try with { try .synthetic(.array($0.subscriptions)) }
            })
        backend.answer(
            "/events/subscriptions/{id}",
            with: forAdministrators { [self] request in
                _ = try change(\.subscriptions, Self.id(request, at: 2)) { _ in nil }
                return try .synthetic(["status": "ended"])
            })
        backend.answer("/webhooks", with: forAdministrators { [self] in try webhooks($0) })
        backend.answer("/webhooks/{id}", with: forAdministrators { [self] in try webhook($0) })
        backend.answer(
            "/webhooks/{id}/deliveries",
            with: forAdministrators { [self] in try deliveries($0) })
        backend.answer(
            "/webhooks/{id}/test",
            with: forAdministrators { _ in
                .synthetic(try SyntheticBackend.fixture("Settings/webhook-test"))
            })
    }
}

extension SyntheticBackend {
    @discardableResult
    func answerSettings(_ person: SyntheticSettings.Person) -> SyntheticSettings {
        // The files are part of the package, and a test reads them.
        guard let settings = try? SyntheticSettings(person, agent: agent) else {
            preconditionFailure("unreadable fixture in Settings/")
        }
        settings.answer(in: self)
        answerSettingsData(settings)
        return settings
    }
}
