import Foundation

// What the Overview reads, recorded with `tests/ui/server/record.py overview`, and the same
// household in the states of `SyntheticScene`.

extension SyntheticBackend {
    func answerOverview() {
        for (path, name) in [
            ("/networth/potential", "potential"), ("/budgets", "budgets"),
            ("/budgets/{id}/status", "budget-status"),
            ("/tokens", "tokens"),
        ] {
            answer(path, fixture: "Overview/\(name)")
        }
        // As the synthetic server, whose bank connection is made up and has brought nothing.
        answer("/connections/{id}/discovered") { _ in
            throw SyntheticRefusal(
                status: 422, sentence: "no fetches yet; sync the connection first")
        }
    }

    /// The Overview's own lists and forecasts. Another page's go to what answered before, so this
    /// comes after those pages.
    func answerOverviewLists() {
        // The days ahead alone; a chart with history is an account page's.
        let charts = handler(of: "/accounts/any/charts/balance")
        answer("/accounts/{id}/charts/balance") { request in
            let id = request.path.split(separator: "/").dropFirst().first.map(String.init)
            let account = try Coding.decoder.decode(JSONValue.self, from: Self.fixture("accounts"))
                .elements.first { $0["id"]?.stringValue == id }
            guard request.isForecastAlone, let name = account?["name"]?.stringValue,
                let chart = try Coding.decoder.decode(
                    JSONValue.self, from: Self.fixture("Overview/forecasts"))[name]
            else {
                guard let charts else { throw SyntheticRefusal.unanswered(request) }
                return try charts(request)
            }
            return try .synthetic(chart.with(["account_id": account?["id"] ?? nil]))
        }
        answerLists { .synthetic(try Self.fixture("Overview/recent")) }
    }

    private func answerLists(recent: @escaping @Sendable () throws -> APIAnswer) {
        let others = handler(of: "/transactions")
        answer("/transactions") { request in
            switch request.overviewList {
            case .coming: return .synthetic(try Self.fixture("Overview/coming"))
            case .recent: return try recent()
            case nil:
                guard let others else { throw SyntheticRefusal.unanswered(request) }
                return try others(request)
            }
        }
    }

    func answer(_ scene: SyntheticScene) {
        switch scene {
        case .empty: answerEmpty()
        case .lostImport: break
        case .member:
            // The person, their own tokens and what they are refused are the settings' answers.
            break
        case .investments, .investmentsTax, .lostLots:
            // The accounts and their holdings are the investments' answers.
            break
        case .loans:
            // The accounts, their terms and their equity are the loans' and properties' answers.
            break
        case .inert: change("/auth/me", fixture: "person") { $0.with(["inert": true]) }
        case .setup:
            answer("/tokens") { _ in try .synthetic([]) }
            answerBank(mapped: false)
        case .newAccounts:
            change("/config", fixture: "Overview/config") { config in
                config.with([
                    "encryption": (config["encryption"] ?? [:]).with([
                        "key_acknowledged_at": "2026-12-01T09:00:00Z"
                    ])
                ])
            }
            answerBank(mapped: true)
        case .failedRead:
            answerLists {
                throw SyntheticRefusal(status: 500, sentence: "The ledger is locked.")
            }
        }
    }

    private func answerEmpty() {
        answerNoSpending()
        for path in ["/accounts", "/budgets", "/connections", "/tokens", "/schedules"] {
            answer(path) { _ in try .synthetic([]) }
        }
        answer("/transactions") { _ in
            try .synthetic([
                "items": [], "total": 0, "has_more": false, "next_cursor": nil, "limit": 8,
                "offset": 0, "did_you_mean": nil,
            ])
        }
        change("/networth/potential", fixture: "Overview/potential") {
            $0.with(["unvested_awards": 0, "unvested_value": "0"])
        }
        change("/attention/summary", fixture: "attention-summary") { summary in
            func none(_ list: String) -> JSONValue {
                .array((summary[list]?.elements ?? []).map { $0.with(["count": 0, "counted": 0]) })
            }
            return summary.with([
                "counted": 0, "types": none("types"), "levels": none("levels"),
            ])
        }
        change("/charts/net-worth", fixture: "net-worth") {
            $0.with([
                "history_start": nil, "points": [], "ranges": ["all"], "range": "all",
                "tiles": [
                    "net_worth": "0", "assets": "0", "liabilities": "0", "change": "0",
                    "change_pct": nil,
                ],
            ])
        }
        change("/charts/spending", fixture: "spending") {
            $0.with([
                "total": "0", "bars": [], "everything_else": nil,
                "tiles": [
                    "spending": "0", "income": "0", "left_over": "0", "left_over_pct": nil,
                    "previous": nil,
                ],
            ])
        }
    }

    private func answerBank(mapped: Bool) {
        func account(_ id: String, _ name: String, mappedTo: JSONValue = nil) -> JSONValue {
            [
                "external_id": .string(id), "name": .string(name), "org": "Woodgrove Bank",
                "currency": "USD", "mapped_account_id": mappedTo, "ignored": false,
            ]
        }
        var accounts = [
            account("syn-1", "Everyday Checking"), account("syn-2", "Rainy Day Savings"),
        ]
        if mapped {
            accounts.append(
                account(
                    "syn-3", "Rewards Card", mappedTo: "00000000-0000-4000-8000-000000000003"))
        }
        let answer = JSONValue.array(accounts)
        // One bank: every connection would bring these accounts.
        self.answer("/connections", fixture: "connections")
        self.answer("/connections/{id}/discovered") { _ in try .synthetic(answer) }
    }

    /// Answers with a fixture after `change`.
    private func change(
        _ path: String, fixture name: String, _ change: @escaping @Sendable (JSONValue) -> JSONValue
    ) {
        answer(path) { _ in
            try .synthetic(
                change(try Coding.decoder.decode(JSONValue.self, from: Self.fixture(name))))
        }
    }
}

extension APIRequest {
    fileprivate enum OverviewList { case coming, recent }

    /// A balance chart of the next 30 days without history.
    fileprivate var isForecastAlone: Bool {
        func has(_ name: String, _ value: String) -> Bool {
            query.contains { $0.name == name && $0.value == value }
        }
        return method == "GET" && has("history", "off") && has("forecast", "30")
    }

    /// Which of the Overview's two lists this asks for: both are across every account, eight rows
    /// long, and from no other page.
    fileprivate var overviewList: OverviewList? {
        guard method == "GET", !query.contains(where: { $0.name == "account" || $0.name == "q" }),
            query.contains(where: { $0.name == "limit" && $0.value == "8" })
        else { return nil }
        let statuses = query.filter { $0.name == "status" }.compactMap(\.value)
        return statuses == ["expected"] ? .coming : statuses.contains("posted") ? .recent : nil
    }
}
