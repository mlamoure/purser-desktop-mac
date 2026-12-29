import Foundation

/// What the synthetic server does with each decision.
extension SyntheticAttention {
    func decide(_ request: APIRequest) throws -> APIAnswer {
        let id = request.segment(1)
        let decision = request.json.text("decision") ?? ""
        let accepts = ["accept", "edit_then_accept"].contains(decision)
        let card = try change(request) { state -> JSONValue in
            if case .object(let edits)? = request.json["edits"], !edits.isEmpty {
                // As the person changed it.
            } else if decision == "edit_then_accept" {
                throw SyntheticRefusal(status: 422, sentence: "edit_then_accept needs edits")
            }
            guard let at = state.cards.firstIndex(where: { $0.text("id") == id }) else {
                throw SyntheticRefusal(
                    status: 422,
                    sentence: "This was already decided; nothing was changed.")
            }
            let card = state.cards.remove(at: at)
            state.decided[id] = (card, accepts ? "accepted" : "rejected")
            if mode == .elsewhere {
                throw SyntheticRefusal(
                    status: 422, sentence: "This was already decided; nothing was changed.")
            }
            return card
        }
        if accepts, let answer = recorded["POST /suggestions/\(id)/decide"] {
            return try .synthetic(answer)
        }
        return try .synthetic(["suggestion": card])
    }

    /// As the server: a confirmed match's card comes back itself, and a refused one as a new card
    /// for the same two rows. Nothing else but a refused split entry can be taken back.
    func undo(_ request: APIRequest) throws -> APIAnswer {
        let id = request.segment(1)
        let card = try change(request) { state -> JSONValue in
            guard let (card, decision) = state.decided[id] else {
                throw SyntheticRefusal(
                    status: 422, sentence: "This suggestion is open; there is nothing to undo.")
            }
            let kind = card.text("kind")
            guard kind == "match" || (kind == "split_backing" && decision == "rejected") else {
                throw SyntheticRefusal(
                    status: 422,
                    sentence: "only a match or split_backing card's decision can be undone")
            }
            state.decided[id] = nil
            let back =
                kind == "match" && decision == "rejected"
                ? card.with(["id": .string(UUID().uuidString.lowercased())]) : card
            state.put(back)
            return back
        }
        return try .synthetic(card)
    }

    func confirmBoth(_ request: APIRequest) throws -> APIAnswer {
        let answer = try answer("POST /matching/confirm-proposals")
        try change(request) { state in
            let ids = request.json.list("suggestion_ids").compactMap(\.stringValue)
            for (id, match) in zip(ids, answer.elements) {
                guard let at = state.cards.firstIndex(where: { $0.text("id") == id }) else {
                    throw SyntheticRefusal(status: 422, sentence: "These no longer compete.")
                }
                state.matches[match.text("id") ?? ""] = state.cards.remove(at: at)
            }
        }
        return try .synthetic(answer)
    }

    func undoBoth(_ request: APIRequest) throws -> APIAnswer {
        try change(request) { state in
            for id in request.json.list("match_ids").compactMap(\.stringValue) {
                guard let card = state.matches.removeValue(forKey: id) else {
                    throw SyntheticRefusal(status: 422, sentence: "This match is not confirmed.")
                }
                state.put(card)
            }
        }
        return APIAnswer(status: 204, body: Data())
    }

    /// `POST /matching/match`: the scheduled row takes the bank row the person picked.
    func match(_ request: APIRequest) throws -> APIAnswer {
        let body = request.json
        try change(request) { _ in }
        return try .synthetic([
            "id": "5b0d8a52-0000-4000-8000-000000000002", "state": "confirmed", "score": 1,
            "expected_id": body["expected_id"] ?? nil, "posted_id": body["posted_id"] ?? nil,
            "bank_text": nil,
        ])
    }

    /// A match that was confirmed on its own goes back to be reviewed.
    func review(_ request: APIRequest) throws -> APIAnswer {
        let id = request.segment(1)
        let row = try change(request) { state -> JSONValue in
            guard let at = state.confirmed.firstIndex(where: { $0.text("match_id") == id }) else {
                throw SyntheticRefusal(status: 404, sentence: "No such match.")
            }
            return state.confirmed.remove(at: at)
        }
        return try .synthetic(row)
    }

    /// `/expected/{id}/{verb}`. Moving, skipping, linking and reminding all take the row off the
    /// list.
    func act(_ request: APIRequest) throws -> APIAnswer {
        let id = request.segment(1)
        let verb = request.segment(2)
        let recorded =
            recorded["POST /expected/\(verb)"] ?? recorded["POST /expected/reschedule"] ?? [:]
        let refusal = try answer("409 /expected/skip")
        let isOpen = try change(request) { state -> Bool in
            guard let at = state.bills.firstIndex(where: { $0.text("transaction_id") == id }) else {
                return false
            }
            state.bills.remove(at: at)
            return mode != .elsewhere
        }
        guard isOpen else {
            return .synthetic(try Coding.encoder.encode(refusal), status: 409)
        }
        return try .synthetic(recorded.with(["transaction_id": .string(id)]))
    }

    func dismiss(_ request: APIRequest) throws -> APIAnswer {
        let body = request.json
        let kind = body.text("kind") ?? ""
        if kind == "uncategorized_other" {
            let decision = body.text("decision")
            try change(request) { $0.isOtherHidden = decision != "restore" }
            return try .synthetic([
                "kind": .string(kind), "hidden": .bool(decision != "restore"),
                "until": decision == "snooze" ? "2027-01-25" : nil,
            ])
        }
        let kinds = kind == "recommended_schedules" ? ["schedule"] : ["split", "trade_rule"]
        let count = try change(request) { state -> Int in
            let open = state.cards.filter { kinds.contains($0.text("kind") ?? "") }.count
            guard body.number("confirm_count") == open else {
                throw SyntheticRefusal(
                    status: 422,
                    sentence: "\(open) open now; re-send with confirm_count=\(open) to reject them "
                        + "all for good")
            }
            state.cards.removeAll { kinds.contains($0.text("kind") ?? "") }
            return open
        }
        return try .synthetic(["kind": .string(kind), "dismissed": .count(count)])
    }

    func price(_ request: APIRequest) throws -> APIAnswer {
        let day = request.json.text("date") ?? ""
        try change(request) { $0.pricedOn = day }
        return try .synthetic(answer("POST /prices"))
    }

    /// A write whose answer the page does not read: a schedule's or a rule's.
    func note(_ request: APIRequest) throws -> APIAnswer {
        try change(request) { _ in }
        return try .synthetic(["id": .string(request.segment(1))])
    }

    func linkPreview(_ request: APIRequest) throws -> APIAnswer {
        let first = request.json.list("transaction_ids").first?.stringValue ?? ""
        let counts = request.json.flag("counts") ? "True" : "False"
        return try .synthetic(answer("/matching/link-preview \(first) \(counts)"))
    }
}

extension SyntheticAttention.State {
    /// Puts a card back among those of its kind.
    fileprivate mutating func put(_ card: JSONValue) {
        let at = cards.firstIndex { $0.text("kind") == card.text("kind") }
        cards.insert(card, at: at ?? cards.endIndex)
    }
}

extension SyntheticBackend {
    /// Everything the Needs Attention page reads and writes.
    @discardableResult func answerAttention(_ mode: SyntheticAttention.Mode? = .asked)
        -> SyntheticAttention
    {
        // The file is part of the package, and a test reads it.
        guard let page = try? SyntheticAttention(mode) else {
            preconditionFailure("unreadable fixture Attention/household.json")
        }
        answer("/attention/summary", with: page.summary)
        answer("/attention/dismiss", with: page.dismiss)
        answer("/suggestions", with: page.suggestions)
        answer("/suggestions/{id}", with: page.suggestion)
        answer("/suggestions/{id}/decide", with: page.decide)
        answer("/suggestions/{id}/undo", with: page.undo)
        answer("/suggestions/attached-automatically") { _ in
            try .synthetic(page.answer("/suggestions/attached-automatically"))
        }
        answer("/matching/unmatched", with: page.unmatched)
        answer("/matching/auto-confirmed") { try page.list(\.confirmed, $0) }
        answer("/matching/competing-proposal/{id}", with: page.competitor)
        answer("/matching/confirm-proposals", with: page.confirmBoth)
        answer("/matching/undo-proposals", with: page.undoBoth)
        answer("/matching/match", with: page.match)
        answer("/matching/link-preview", with: page.linkPreview)
        answer("/matching/{id}/review", with: page.review)
        answer("/merges") { try page.list(\.merges, $0) }
        answer("/holdings/portfolio", with: page.portfolio)
        answer("/prices", with: page.price)
        answer("/rules/{id}/state", with: page.note)
        // Bills answers the reads of a schedule.
        let schedule = handler(of: "/schedules/{id}")
        answer("/schedules/{id}") { request in
            if request.method == "PATCH" { return try page.note(request) }
            guard let schedule else { throw SyntheticRefusal.unanswered(request) }
            return try schedule(request)
        }
        answer("/expected/{id}/{verb}") { request in
            request.method == "GET"
                ? try .synthetic(page.answer(request.path)) : try page.act(request)
        }
        for path in [
            "/transactions/review-summary", "/matching/proposed", "/connections/inventory",
            "/rules", "/expected/{id}",
        ] {
            answer(path) { request in
                guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
                return try .synthetic(page.answer(request.path))
            }
        }
        // Two accounts that items are about are in this recording only. They are named where the
        // app asks for names, and stay out of the lists with balances.
        let accounts = handler(of: "/accounts")
        answer("/accounts") { request in
            guard let open = try accounts?(request) else {
                throw SyntheticRefusal.unanswered(request)
            }
            guard request.method == "GET", request.value("include_closed") == "true",
                request.value("include_balances") != "true"
            else { return open }
            let accounts = try open.decode(JSONValue.self).elements
            let paths = Set(accounts.compactMap { $0.text("path") })
            let more = try page.answer("/accounts?include_hidden=true&include_closed=true")
            return try .synthetic(
                .array(accounts + more.elements.filter { !paths.contains($0.text("path") ?? "") }))
        }
        return page
    }
}

extension SyntheticAttention.Mode {
    /// What the environment asks for. Nothing in a release build.
    static var asked: SyntheticAttention.Mode? {
        #if DEBUG
            ProcessInfo.processInfo.environment["PURSER_SYNTHETIC_ATTENTION"].flatMap(Self.init)
        #else
            nil
        #endif
    }
}
