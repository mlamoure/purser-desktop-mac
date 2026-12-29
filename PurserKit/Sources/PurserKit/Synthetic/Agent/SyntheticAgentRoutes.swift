import Foundation

/// The agent requests as the server answers them.
extension SyntheticBackend {
    // The newest answer to a path comes first, so the ones with a name follow `{id}`.
    func answerAgent() {
        answer("/config/agent-ui") { [agent] in try agent.settings($0) }
        answer("/config") { [agent] in try agent.configure($0) }
        answer("/agent-requests") { [agent] in try agent.requests($0) }
        answer("/agent-requests/{id}") { [agent] in try agent.request($0) }
        answer("/agent-requests/{id}/changes") { [agent] in try agent.changes($0) }
        answer("/agent-requests/{id}/reply") { [agent] in try agent.reply($0) }
        answer("/agent-requests/{id}/seen") { [agent] in try agent.see($0) }
        answer("/agent-requests/{id}/resend") { [agent] in try agent.resend($0) }
        answer("/agent-requests/questions", fixture: "Agent/questions")
        answer("/agent-requests/clear") { [agent] in try agent.clear($0) }
        answer("/agent-requests/summary") { [agent] in try agent.summary($0) }
        answer("/transactions/{id}") { [register] request in
            guard request.method == "GET", let id = request.path.split(separator: "/").last,
                let row = register.transaction(String(id))
            else {
                throw SyntheticRefusal(status: 404, sentence: "No such transaction.")
            }
            return try .synthetic(row)
        }
    }
}

extension SyntheticAgent {
    fileprivate func summary(_ request: APIRequest) throws -> APIAnswer {
        try with { state in
            func count(_ status: String) -> JSONValue {
                .number(Decimal(state.requests.count { $0.status == status }))
            }
            let unseen = state.requests.count { $0.status == "answered" && $0.seenAt == nil }
            return try .synthetic([
                "queued": count("queued"), "claimed": count("claimed"),
                "answered_unseen": .number(Decimal(unseen)),
                "agent": [
                    "state": .string(state.presence), "name": .string(state.name),
                    "icon_url": state.icon.map { .string("/agent-ui/icon.svg?v=\($0)") } ?? .null,
                    "last_heard_at": Self.time(state.lastHeard),
                    "token_name": state.tokenName.map { .string($0) } ?? nil,
                ],
            ])
        }
    }

    fileprivate func settings(_ request: APIRequest) throws -> APIAnswer {
        try with { state in
            try .synthetic([
                "agent_ui_enabled": .bool(state.isEnabled), "agent_ui_name": .string(state.name),
                "agent_ui_icon": nil, "agent_ui_expire_days": 7,
                "public_url": "https://purser.example.com:8443",
            ])
        }
    }

    fileprivate func configure(_ request: APIRequest) throws -> APIAnswer {
        if request.method == "GET" {
            return .synthetic(try SyntheticBackend.fixture("Overview/config"))
        }
        guard request.method == "PUT", case .json(let body)? = request.body,
            case .bool(let isOn)? = body["agent_ui_enabled"]
        else { throw SyntheticRefusal.unanswered(request) }
        with { $0.isEnabled = isOn }
        return try .synthetic([:])
    }

    // MARK: Lists

    fileprivate func requests(_ request: APIRequest) throws -> APIAnswer {
        if request.method == "POST" { return try create(request) }
        func value(_ name: String) -> String? { request.query.first { $0.name == name }?.value }
        let isForPins = value("for_pins") == "true"
        let limit = value("limit").flatMap(Int.init) ?? 30
        return try with { state in
            var listed = state.requests.filter { request in
                guard isForPins else { return true }
                let age = request.answeredAt.map { Date().timeIntervalSince($0) } ?? 0
                return request.isOpen
                    || (request.status == "answered" && age < AgentThreadItem.pinLife)
            }
            // Open ones first in the list, then the newest.
            func rank(_ request: Request) -> (Int, Date, String) {
                (!isForPins && request.isOpen ? 1 : 0, request.createdAt, request.id)
            }
            listed.sort { rank($0) > rank($1) }
            if let last = value("before_id"),
                let place = listed.firstIndex(where: { $0.id == last })
            {
                listed.removeFirst(place + 1)
            }
            return try .synthetic(.array(listed.prefix(limit).map(\.item)))
        }
    }

    // MARK: One request

    private func id(_ request: APIRequest) -> String {
        request.path.split(separator: "/").dropFirst().first.map(String.init) ?? ""
    }

    private static func found(_ id: String, in state: State) throws -> Int {
        guard let index = state.index(id) else {
            throw SyntheticRefusal(status: 404, sentence: "Request not found.")
        }
        return index
    }

    fileprivate func request(_ request: APIRequest) throws -> APIAnswer {
        try with { try .synthetic($0.requests[Self.found(id(request), in: $0)].json) }
    }

    fileprivate func changes(_ request: APIRequest) throws -> APIAnswer {
        try with { state in
            let request = state.requests[try Self.found(id(request), in: state)]
            func key(_ kind: JSONValue?, _ id: JSONValue?) -> JSONValue {
                ["kind": kind ?? nil, "id": id ?? nil]
            }
            let told = Set(request.reported.map { key($0["kind"], $0["id"]) })
            let recorded = request.record.map { key($0["entity_type"], $0["entity_id"]) }
            return try .synthetic([
                "reported": .array(request.reported), "record": .array(request.record),
                "unreported": .array(Set(recorded).subtracting(told).map(\.self)),
                "overlap": false, "answer_record_counts": .object(request.counts),
                "active_record_count": .number(Decimal(request.active)),
            ])
        }
    }

    // MARK: Writes

    /// The person's own words and mode, checked as the server checks them.
    private func message(_ request: APIRequest) throws -> (body: JSONValue, text: String) {
        if let refusal = with({ $0.refusal }) {
            throw SyntheticRefusal(status: 503, sentence: refusal)
        }
        guard request.method == "POST", case .json(let body)? = request.body,
            let text = body["text"]?.stringValue
        else { throw SyntheticRefusal.unanswered(request) }
        let length = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : text.count
        guard (1...AgentLimits.text).contains(length) else {
            throw SyntheticRefusal(
                status: 422, sentence: "The text has between 1 and 4,000 characters.")
        }
        return (body, text)
    }

    private func create(_ request: APIRequest) throws -> APIAnswer {
        let (body, text) = try message(request)
        let anchors = body["anchors"]?.elements ?? []
        guard (1...AgentLimits.items).contains(anchors.count),
            anchors.allSatisfy({ $0["kind"]?.stringValue != nil && !$0.holdsNull })
        else {
            throw SyntheticRefusal(status: 422, sentence: "A request has between 1 and 20 items.")
        }
        return try with { state in
            try .synthetic(
                Self.add(
                    text, mode: body["mode"]?.stringValue ?? "question", anchors: anchors,
                    view: body["view"] ?? nil, to: &state))
        }
    }

    private static func add(
        _ text: String, mode: String, anchors: [JSONValue], view: JSONValue, to state: inout State
    ) -> JSONValue {
        var request = Request(
            id: identifier(&state), mode: mode, anchors: anchors, view: view, createdAt: Date(),
            queuedAt: Date())
        request.entries = [
            entry("question", text, author: person, &state).with(["mode": .string(mode)])
        ]
        state.requests.append(request)
        return request.json
    }

    fileprivate func reply(_ request: APIRequest) throws -> APIAnswer {
        let (body, text) = try message(request)
        return try with { state in
            let index = try Self.found(id(request), in: state)
            var request = state.requests[index]
            guard request.isOpen || request.status == "answered" else {
                throw SyntheticRefusal(
                    status: 409, sentence: "This request is closed. Resend it instead.")
            }
            let last = request.last("question", "reply")?["mode"]?.stringValue
            let mode = body["mode"]?.stringValue ?? last ?? request.mode
            let entry = Self.entry("reply", text, author: Self.person, &state)
            request.entries.append(entry.with(["mode": .string(mode)]))
            // What the agent holds now is still what it was asked before.
            if request.status == "queued" { request.mode = mode }
            if request.status == "answered" { request.queue() }
            state.requests[index] = request
            return try .synthetic(request.json)
        }
    }

    fileprivate func see(_ request: APIRequest) throws -> APIAnswer {
        guard case .json(let body)? = request.body else {
            throw SyntheticRefusal.unanswered(request)
        }
        return try with { state in
            let index = try Self.found(id(request), in: state)
            if state.requests[index].last("answer")?["id"] == body["answer_id"] {
                state.requests[index].seenAt = Date()
            }
            return try .synthetic(state.requests[index].json)
        }
    }

    fileprivate func resend(_ request: APIRequest) throws -> APIAnswer {
        try with { state in
            let old = state.requests[try Self.found(id(request), in: state)]
            let last = old.last("question", "reply")
            return try .synthetic(
                Self.add(
                    last?["text"]?.stringValue ?? "", mode: last?["mode"]?.stringValue ?? old.mode,
                    anchors: old.anchors, view: old.view, to: &state))
        }
    }

    fileprivate func clear(_ request: APIRequest) throws -> APIAnswer {
        try with { state in
            let queued = state.requests.indices.filter { state.requests[$0].status == "queued" }
            for index in queued { state.requests[index].status = "cleared" }
            return try .synthetic(["cleared": .number(Decimal(queued.count))])
        }
    }
}

extension SyntheticAgent.Request {
    /// What the list and the thread have in common.
    private var shared: [String: JSONValue] {
        var kinds: [JSONValue] = []
        for kind in anchors.compactMap({ $0["kind"] }) where !kinds.contains(kind) {
            kinds.append(kind)
        }
        let text = last("question", "reply")?["text"]?.stringValue ?? ""
        return [
            "id": .string(id), "mode": .string(mode), "status": .string(status),
            "kinds": .array(kinds), "created_at": SyntheticAgent.time(createdAt),
            "queued_at": SyntheticAgent.time(queuedAt),
            "text_preview": .string(String(text.prefix(120))), "follow_up": .bool(isFollowUp),
            "answered_at": SyntheticAgent.time(answeredAt), "seen_at": SyntheticAgent.time(seenAt),
        ]
    }

    var item: JSONValue {
        .object(shared).with([
            "transaction_ids": .array(anchors.compactMap { $0["transaction_id"] }),
            "holdings": .array(
                anchors.filter { $0["kind"] == "holding" }.map {
                    ["symbol": $0["symbol"] ?? nil, "account_id": $0["account_id"] ?? nil]
                }),
        ])
    }

    var json: JSONValue {
        .object(shared).with([
            "anchors": .array(anchors), "view": view, "asker_name": .string(SyntheticAgent.person),
            "prompt": nil, "prompt_version": "synthetic", "claim_id": nil, "claimed_by": nil,
            "claimed_at": SyntheticAgent.time(claimedAt), "lease_until": nil,
            "outcome": outcome.map { .string($0) } ?? nil, "entries": .array(entries),
        ])
    }
}

extension JSONValue {
    fileprivate var holdsNull: Bool {
        if case .object(let members) = self { members.values.contains(.null) } else { false }
    }
}
