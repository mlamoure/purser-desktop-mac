import Foundation

extension SyntheticAccountOptions {
    // MARK: Reconcile

    /// The recorded list of an account, and its cleared balance on the days before. An account that
    /// was not recorded has nothing to clear.
    private func recording(_ account: JSONValue) -> JSONValue {
        let balance = account["balance"] ?? "0.0000"
        return Self.recorded("reconcile")[account["path"]?.stringValue ?? ""] ?? [
            "list": [
                "account_id": account["id"] ?? .null, "currency": account["currency"] ?? .null,
                "as_of": .string(today.iso), "cleared_balance": balance, "online_balance": .null,
                "items": [],
            ], "cleared_on": [:],
        ]
    }

    /// The path may have been changed since.
    private func original(_ id: String) throws -> JSONValue {
        try read(id).with(["path": earlierPath(id)])
    }

    private func earlierPath(_ id: String) -> JSONValue {
        let known = try? earlier("/accounts/\(id)")(.get("/accounts/\(id)"))
        return (try? known?.decode(JSONValue.self))?["path"] ?? .null
    }

    private func list(_ id: String, through day: LedgerDay?) throws -> JSONValue {
        let recording = try recording(original(id))
        let list = recording["list"] ?? .null
        let day = day ?? today
        let (cleared, sum) = state.withLock { ($0.cleared[id] ?? [], $0.clearedSum[id] ?? .zero) }
        let before =
            recording["cleared_on"]?[day.iso]?.stringValue
            ?? list["cleared_balance"]?
            .stringValue
        let items = (list["items"]?.elements ?? []).filter { item in
            !cleared.contains(item["transaction_id"]?.stringValue ?? "")
                && (item["date"]?.stringValue ?? "") <= day.iso
        }
        return list.with([
            "as_of": .string(day.iso), "items": .array(items),
            "cleared_balance": .string(
                Money.known([before.flatMap(Money.init) ?? .zero, sum]).stored),
        ])
    }

    func notCleared(_ request: APIRequest) throws -> APIAnswer {
        guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
        return try .synthetic(
            list(request.segment(1), through: request.value("as_of").flatMap(LedgerDay.init)))
    }

    func reconcile(_ request: APIRequest) throws -> APIAnswer {
        let id = request.segment(1)
        let body = request.json
        guard request.method == "POST", let day = body["as_of"]?.stringValue,
            let asOf = LedgerDay(day),
            let statement = body["statement_balance"]?.stringValue.flatMap(Money.init)
        else { throw SyntheticRefusal.unanswered(request) }
        guard asOf <= today else {
            throw SyntheticRefusal(
                status: 422,
                sentence: "as_of \(day) is in the future; reconcile a statement date on or before "
                    + today.iso)
        }
        let account = try read(id)
        // What a card's statement shows is owed.
        let target = account["type"] == "credit_card" ? statement.negated : statement
        if body["component"] == "cash" {
            return try cash(request, account, target)
        }
        guard case .array(let included)? = body["included_ids"] else {
            throw SyntheticRefusal.unanswered(request)
        }
        let list = try list(id, through: asOf)
        let ids = Set(included.compactMap(\.stringValue))
        let items = (list["items"]?.elements ?? []).filter {
            ids.contains($0["transaction_id"]?.stringValue ?? "")
        }
        let found = Set(items.compactMap { $0["transaction_id"]?.stringValue })
        let unknown = ids.subtracting(found).sorted()
        guard unknown.isEmpty else {
            throw SyntheticRefusal(
                status: 422,
                sentence: "\(account["path"]?.stringValue ?? "") does not list these as not "
                    + "cleared on or before \(day): \(unknown.joined(separator: ", "))")
        }
        let cleared = list["cleared_balance"]?.stringValue.flatMap(Money.init) ?? .zero
        let ticked = Money.known(items.compactMap { $0["amount"]?.stringValue.flatMap(Money.init) })
        let total = Money.known([cleared, ticked])
        let difference = Money.known([target, total.negated])
        // The bank clears its own pending rows when it posts them.
        let own = items.filter { $0["kind"] != "pending_at_bank" }
        if body["dry_run"] == false {
            save(id, own, difference: difference, asOf: asOf, account)
        }
        return try .synthetic([
            "account_id": .string(id), "as_of": .string(day), "basis": "posted",
            "statement_balance": .string(statement.stored),
            "target_balance": .string(target.stored),
            "ledger_balance": .string(total.stored), "adjustment": .string(difference.stored),
            "category": difference.isZero ? .null : "expenses.reconciliation_adjustments",
            "last_reconciled_on": .string(day), "rows_cleared": .number(Decimal(own.count)),
            "cleared_balance": .string(cleared.stored), "included_total": .string(ticked.stored),
            "included_count": .number(Decimal(items.count)), "dry_run": body["dry_run"] ?? false,
        ])
    }

    private func save(
        _ id: String, _ items: [JSONValue], difference: Money, asOf: LedgerDay, _ account: JSONValue
    ) {
        let ids = items.compactMap { $0["transaction_id"]?.stringValue }
        let sum = items.compactMap { $0["amount"]?.stringValue.flatMap(Money.init) } + [difference]
        state.withLock { state in
            state.cleared[id, default: []].formUnion(ids)
            state.clearedSum[id] = .known([state.clearedSum[id] ?? .zero] + sum)
        }
        let balance = account["balance"]?.stringValue.flatMap(Money.init) ?? .zero
        change(
            id,
            [
                "last_reconciled_on": .string(asOf.iso),
                "balance": .string(Money.known([balance, difference]).stored),
            ])
        // The register's rings follow, where the account's rows were recorded.
        self.account.change(
            ids.compactMap { number in
                let read = APIRequest.get("/transactions/\(number)", query: [("account", id)])
                let row = try? self.account.transaction(read)?.decode(JSONValue.self)
                return row.map { (row: $0.with(["clearing_status": "cleared"]), after: nil) }
            }, gone: [])
    }

    private func cash(_ request: APIRequest, _ account: JSONValue, _ target: Money) throws
        -> APIAnswer
    {
        guard let empty = Self.recorded("cash").elements.first?["answer"] else {
            throw SyntheticRefusal.unanswered(request)
        }
        guard account["holdings_source"] == "manual" else {
            throw SyntheticRefusal(
                status: 422, sentence: "brokerage cash reconciliation requires manual holdings")
        }
        let register = state.withLock { $0.clearedSum[account.number] ?? .zero }
        let difference = Money.known([target, register.negated])
        if request.json["dry_run"] == false {
            state.withLock { $0.clearedSum[account.number] = target }
            change(account.number, ["last_reconciled_on": request.json["as_of"] ?? .null])
        }
        return try .synthetic(
            empty.with([
                "account_id": .string(account.number), "as_of": request.json["as_of"] ?? .null,
                "basis": request.json["basis"] ?? "posted",
                "statement_balance": .string(target.stored),
                "target_balance": .string(target.stored), "balance_today": .string(target.stored),
                "ledger_balance": .string(register.stored),
                "adjustment": .string(difference.stored),
                "last_reconciled_on": request.json["as_of"] ?? .null,
                "category": difference.isZero ? .null : "expenses.reconciliation_adjustments",
                "dry_run": request.json["dry_run"] ?? false,
            ]))
    }

    // MARK: Merges

    /// An entry is one line of a split, so its transaction may stay while the line goes.
    private func key(_ entry: JSONValue) -> String {
        guard case .number(let line)? = entry["line"] else { return "" }
        return "\(entry["transaction_id"]?.stringValue ?? ""):\(line)"
    }

    func merges(_ request: APIRequest) throws -> APIAnswer {
        if request.method == "POST" { return try merge(request) }
        let merged = state.withLock(\.merged)
        let answer = try earlier("/merges")(request)
        guard request.method == "GET", !merged.isEmpty else { return answer }
        func isThere(row: JSONValue) -> Bool {
            !merged.contains(row["transaction_id"]?.stringValue ?? "")
        }
        func isThere(entry: JSONValue) -> Bool { !merged.contains(key(entry)) }
        let groups = try answer.decode(JSONValue.self).elements.map { group in
            func kept(_ name: String, _ isKept: (JSONValue) -> Bool) -> JSONValue {
                .array((group[name]?.elements ?? []).filter(isKept))
            }
            return group.with([
                "entries": kept("entries", isThere(entry:)), "rows": kept("rows", isThere(row:)),
                "combinations": kept("combinations") { found in
                    isThere(row: found["row"] ?? .null)
                        && (found["entries"]?.elements ?? []).allSatisfy(isThere(entry:))
                },
            ])
        }
        // The server lists an account only while an entry waits on it.
        return try .synthetic(.array(groups.filter { $0["entries"] != [] }))
    }

    private func merge(_ request: APIRequest) throws -> APIAnswer {
        let body = request.json
        guard let id = body["account"]?.stringValue,
            let group = try merges(.get("/merges", query: [("account", id)]))
                .decode(JSONValue.self).elements.first(where: { $0["account_id"] == .string(id) })
        else { throw SyntheticRefusal.unanswered(request) }
        let keys = (body["entries"]?.elements ?? []).map(key)
        let ids = (body["row_ids"]?.elements ?? []).compactMap(\.stringValue)
        let entries = (group["entries"]?.elements ?? []).filter { keys.contains(key($0)) }
        let rows = (group["rows"]?.elements ?? []).filter {
            ids.contains($0["transaction_id"]?.stringValue ?? "")
        }
        guard !entries.isEmpty, entries.count == keys.count, rows.count == ids.count else {
            throw SyntheticRefusal.unanswered(request)
        }
        func total(_ parts: [JSONValue]) -> Money {
            .known(parts.compactMap { $0["amount"]?.stringValue.flatMap(Money.init) })
        }
        guard total(entries) == total(rows) else {
            throw SyntheticRefusal(
                status: 422,
                sentence: "the entries book \(total(entries).stored) on "
                    + "\(group["account"]?.stringValue ?? "") and the bank "
                    + "transactions sum to \(total(rows).stored): a match's entries and bank "
                    + "transactions sum exactly the same (a rounding difference stays an explicit line on the split)"
            )
        }
        let isDry = body["dry_run"] == true
        if !isDry { state.withLock { $0.merged.formUnion(keys + ids) } }
        return try .synthetic([
            "merge_id": isDry ? .null : "00000000-0000-4000-8000-00000000a001",
            "dry_run": .bool(isDry), "kind": "feed_rows", "account": group["account"] ?? .null,
            "account_id": .string(id), "automatic": false, "converted": false,
            // The day of the bank's last row.
            "date": rows.compactMap { $0["date"]?.stringValue }.max().map(JSONValue.string)
                ?? .null,
            "amount": .string(total(entries).stored), "entries": .array(entries),
            "rows": .array(rows), "created_at": .null, "unmerged_at": .null, "unmerged": false,
            "link_rule": .null,
        ])
    }
}

extension SyntheticBackend {
    /// What the Account menu reads and writes. It comes after the pages that answer some of the
    /// same paths, and adds its changes to theirs.
    func answerAccountOptions(_ account: SyntheticAccount) {
        let paths = ["/accounts", "/accounts/{id}", "/merges"]
        let before = paths.reduce(into: [String: Handler]()) { $0[$1] = handler(of: $1) }
        // The files are part of the package, and a test reads them.
        guard let clock = try? Self.fixture("clock"),
            let now = try? Coding.decoder.decode(JSONValue.self, from: clock),
            let today = now["ledger_today"]?.stringValue.flatMap(LedgerDay.init)
        else { preconditionFailure("unreadable fixture clock.json") }
        let options = SyntheticAccountOptions(account: account, today: today) { path in
            let known = path.hasPrefix("/accounts/") ? "/accounts/{id}" : path
            return before[known] ?? { throw SyntheticRefusal.unanswered($0) }
        }
        answer("/accounts") { try options.accounts($0) }
        answer("/accounts/{id}") { try options.detail($0) }
        answer("/accounts/{id}/close") { try options.close($0) }
        answer("/accounts/{id}/reopen") { try options.reopen($0) }
        answer("/accounts/{id}/starting-balance") { try options.start($0) }
        answer("/accounts/{id}/statement-cycle") { try options.cycle($0) }
        answer("/accounts/{id}/not-cleared") { try options.notCleared($0) }
        answer("/accounts/{id}/reconcile") { try options.reconcile($0) }
        answer("/merges") { try options.merges($0) }
    }
}

extension Money {
    /// The synthetic amounts are small enough for their sum to be known.
    fileprivate static func known(_ amounts: [Money]) -> Money { sum(amounts) ?? .zero }
}
