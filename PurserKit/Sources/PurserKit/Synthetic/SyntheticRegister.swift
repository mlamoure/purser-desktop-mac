import Foundation
import Synchronization

/// The synthetic server's side of the register: it filters, sorts, pages and adds up, as the
/// server does, because the app itself never may.
final class SyntheticRegister: Sendable {
    private struct State {
        var ledger: SyntheticLedger
        /// The rows of the last selection, so that scrolling does not sort 50,000 rows per page.
        var last: (selection: Selection, rows: [SyntheticLedger.Row])?
    }

    private let state: Mutex<State>
    private let accountList: [JSONValue]
    private let row: JSONValue
    private let categoryNames: [String: String]

    init(rows: Int) {
        // The files are part of the package, and a test reads each of them.
        func list(_ name: String) -> JSONValue {
            guard let data = try? SyntheticBackend.fixture(name),
                let value = try? Coding.decoder.decode(JSONValue.self, from: data)
            else { preconditionFailure("unreadable fixture \(name).json") }
            return value
        }
        accountList = list("accounts").elements
        row = list("transactions")["items"]?.elements.first ?? [:]
        categoryNames = Dictionary(
            list("categories").elements.compactMap { category in
                guard let path = category["path"]?.stringValue,
                    let name = category["name"]?.stringValue
                else { return nil }
                return (path, name)
            }, uniquingKeysWith: { first, _ in first })
        let kept = accountList.filter {
            ["checking", "savings", "credit_card"].contains($0["type"]?.stringValue)
        }.compactMap { account -> SyntheticLedger.Account? in
            guard let id = account["id"]?.stringValue, let path = account["path"]?.stringValue,
                let currency = account["currency"]?.stringValue,
                let balance = account["balance"]?.stringValue.flatMap({
                    syntheticAmount($0) as Int?
                })
            else { return nil }
            return .init(id: id, path: path, currency: currency, balance: balance)
        }
        let largest =
            kept.filter { $0.path == Self.largest } + kept.filter { $0.path != Self.largest }
        guard let today = list("clock")["ledger_today"]?.stringValue.flatMap(LedgerDay.init) else {
            preconditionFailure("clock.json has no day")
        }
        state = Mutex(State(ledger: .init(accounts: largest, rows: rows, today: today)))
    }

    /// The account that holds the 50,000 rows.
    static let largest = "assets.everyday_checking"

    /// Changes the rows as a write to the server would. For the pages that answer writes.
    func change(_ body: @Sendable (inout [SyntheticLedger.Row]) -> Void) {
        state.withLock {
            $0.ledger.change(body)
            $0.last = nil
        }
    }

    // MARK: Reads

    func accounts(_ request: APIRequest) throws -> APIAnswer {
        guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
        if request["include_balances"] == "true" { return try .synthetic(.array(accountList)) }
        // The server leaves them out unless asked.
        return try .synthetic(.array(accountList.map { $0.with(["balance": nil]) }))
    }

    func balanceChart(_ request: APIRequest) throws -> APIAnswer {
        let id = request.path.split(separator: "/").dropFirst().first.map(String.init)
        guard request.method == "GET",
            let account = accountList.first(where: { $0["id"]?.stringValue == id })
        else { throw SyntheticRefusal(status: 404, sentence: "No such account.") }
        let kind =
            switch account["type"]?.stringValue {
            case "credit_card": "balance-card"
            case "brokerage": "balance-brokerage"
            default: "balance"
            }
        let chart = try Coding.decoder.decode(
            JSONValue.self, from: SyntheticBackend.fixture(kind))
        return try .synthetic(chart.with(["account_id": account["id"] ?? nil]))
    }

    func page(_ request: APIRequest) throws -> APIAnswer {
        guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
        let limit = Int(request["limit"] ?? "50") ?? 0
        let offset = Int(request["offset"] ?? "0") ?? -1
        guard (1...200).contains(limit), offset >= 0 else {
            throw SyntheticRefusal(status: 422, sentence: "limit is 1 to 200 and offset 0 or more.")
        }
        let (rows, accounts) = try selected(
            request, paging: ["limit", "offset", "after", "include_total"])
        var start = offset
        // As the server: only the newest-first register has cursors.
        let hasCursors = (request["sort"] ?? "date") == "date" && request["direction"] != "asc"
        if let after = request["after"] {
            guard hasCursors, let place = rows.firstIndex(where: { $0.id == after }) else {
                throw SyntheticRefusal(status: 422, sentence: "after is not a row of this list.")
            }
            start += place + 1
        }
        let page = rows.dropFirst(start).prefix(limit)
        let more = start + page.count < rows.count
        let counted = request["after"] == nil && request["include_total"] != "false"
        return try .synthetic([
            "items": .array(page.map { json($0, in: accounts) }),
            "total": counted ? .number(Decimal(rows.count)) : nil,
            "has_more": .bool(more),
            "next_cursor": more && hasCursors ? page.last.map { .string($0.id) } ?? nil : nil,
            "limit": .number(Decimal(limit)), "offset": .number(Decimal(offset)),
            // The one word the recorded server was asked with a mistake in it.
            "did_you_mean": request["q"]?.lowercased() == "cofee" ? "coffee" : nil,
        ])
    }

    func transaction(_ request: APIRequest) throws -> APIAnswer {
        guard request.method == "GET", let id = request.path.split(separator: "/").last,
            let row = transaction(String(id))
        else {
            throw SyntheticRefusal(status: 404, sentence: "No such transaction.")
        }
        return try .synthetic(row)
    }

    /// One row with its postings, as `GET /transactions/{id}` has it.
    func transaction(_ id: String) -> JSONValue? {
        let (row, accounts) = state.withLock { state in
            (state.ledger.rows.first { $0.id == id }, state.ledger.accounts)
        }
        guard let row else { return nil }
        let account = accounts[row.account]
        return json(row, in: accounts).with([
            "content_hash": nil, "source_fetch_id": nil, "created_by": nil,
            "postings": [
                [
                    "id": .string(row.id), "account_id": .string(account.id),
                    "account_path": .string(account.path), "currency": .string(account.currency),
                    "amount": .string(syntheticAmount(row.amount)), "memo": nil,
                ]
            ],
        ])
    }

    var newest: String? { state.withLock { $0.ledger.rows.max { $0.day < $1.day }?.id } }

    /// What the server calls a row when an agent names it.
    func label(_ id: String) -> String? { transaction(id)?["payee"]?.stringValue }

    func totals(_ request: APIRequest) throws -> APIAnswer {
        guard request.method == "POST", case .json(let body) = request.body else {
            throw SyntheticRefusal.unanswered(request)
        }
        let (rows, accounts) = try selected(request, paging: [])
        let excluded = Set(body["excluded_ids"]?.elements.compactMap(\.stringValue) ?? [])
        var chosen = rows.filter { !excluded.contains($0.id) }
        if case .array(let ids)? = body["transaction_ids"] {
            let wanted = Set(ids.compactMap(\.stringValue))
            chosen = state.withLock { $0.ledger.rows.filter { wanted.contains($0.id) } }
        }
        let sums = Dictionary(grouping: chosen) { accounts[$0.account].currency }
            .mapValues { $0.reduce(0) { $0 + $1.amount } }
        return try .synthetic([
            "count": .number(Decimal(chosen.count)), "without_amount": 0,
            "totals": .array(
                sums.sorted { $0.key < $1.key }.map {
                    ["currency": .string($0.key), "total": .string(syntheticAmount($0.value))]
                }),
        ])
    }

    /// Payees used in `account` first, then names that start with `q`, then the most used.
    func payees(_ request: APIRequest) throws -> APIAnswer {
        guard request.method == "GET" else { throw SyntheticRefusal.unanswered(request) }
        let typed = request["q"]?.lowercased() ?? ""
        let (all, own) = state.withLock { state in
            let account = state.ledger.accounts.firstIndex {
                $0.id == request["account"] || $0.path == request["account"]
            }
            let rows = state.ledger.rows.filter(\.cleared)
            return (rows, rows.filter { $0.account == account })
        }
        let last = Dictionary(own.map { ($0.payee, $0.category) }) { newest, _ in newest }
        var found: [Payee] = []
        for (name, rows) in Dictionary(grouping: all, by: \.payee) {
            let words = name.lowercased().split(separator: " ")
            let starts = name.lowercased().hasPrefix(typed)
            guard typed.isEmpty || starts || words.contains(where: { $0.hasPrefix(typed) })
            else { continue }
            found.append(
                Payee(
                    name: name, category: last[name], starts: starts, count: rows.count,
                    lastUsed: rows[0].day))
        }
        let limit = Int(request["limit"] ?? "") ?? 8
        let items = found.sorted { $0.rank < $1.rank }.prefix(limit).map { payee -> JSONValue in
            [
                "payee": .string(payee.name), "count": .number(Decimal(payee.count)),
                "last_used": .string(payee.lastUsed.iso),
                "category": payee.category.map { .string($0) } ?? nil,
            ]
        }
        return try .synthetic(["items": .array(items)])
    }

    private struct Payee {
        let name: String
        /// Set when the payee was used in the account asked about.
        let category: String?
        let starts: Bool
        let count: Int
        let lastUsed: LedgerDay

        var rank: (Int, Int, Int, String) {
            (category == nil ? 1 : 0, starts ? 0 : 1, -count, name)
        }
    }

    private func json(
        _ row: SyntheticLedger.Row, in accounts: [SyntheticLedger.Account]
    ) -> JSONValue {
        self.row.with([
            "id": .string(row.id), "date": .string(row.day.iso), "payee": .string(row.payee),
            "description": .string(row.payee), "memo": row.memo.map { .string($0) } ?? nil,
            "status": .string(row.status), "amount": .string(syntheticAmount(row.amount)),
            "balance": row.balance.map { .string(syntheticAmount($0)) } ?? nil,
            "account_path": .string(accounts[row.account].path),
            "category_path": .string(row.category),
        ])
    }

    // MARK: Filters and order

    /// What a request selects and in which order, without the page it asks for.
    private struct Selection: Equatable {
        var account: Int?
        /// The accounts that the inclusion and exclusion filters leave, nil for every one.
        var accounts: Set<Int>?
        var category: String?
        var payee: String?
        var words: [String] = []
        var start: LedgerDay?
        var end: LedgerDay?
        var statuses: Set<String> = ["pending", "posted"]
        var none = false
        var sort = "date"
        var descending = true
    }

    private func selected(
        _ request: APIRequest, paging: Set<String>
    ) throws -> (rows: [SyntheticLedger.Row], accounts: [SyntheticLedger.Account]) {
        try state.withLock { state in
            var selection = try Self.selection(
                request, ignoring: paging, accounts: state.ledger.accounts)
            selection.accounts = chosenAccounts(request, state.ledger.accounts)
            if state.last?.selection != selection {
                state.last = (selection, order(state.ledger.rows, selection))
            }
            return (state.last?.rows ?? [], state.ledger.accounts)
        }
    }

    private static func selection(
        _ request: APIRequest, ignoring: Set<String>, accounts: [SyntheticLedger.Account]
    ) throws -> Selection {
        var selection = Selection()
        var statuses: Set<String> = []
        for item in request.query where !ignoring.contains(item.name) {
            let value = item.value ?? ""
            switch item.name {
            case "account":
                selection.account = accounts.firstIndex { $0.id == value || $0.path == value }
                // An account without rows here, a brokerage for example, has an empty register.
                selection.none = selection.account == nil
            case "category": selection.category = value
            case "payee": selection.payee = value
            case "q":
                selection.words = value.lowercased().split(separator: " ").map(String.init)
                guard selection.words.allSatisfy({ $0.allSatisfy(\.isLetter) }) else {
                    throw unsupported("search operators")
                }
            case "start": selection.start = LedgerDay(value)
            case "end": selection.end = LedgerDay(value)
            // The rows no bank has listed yet are the only ones ahead here; none waits for a bank.
            case "status": statuses.insert(value == "upcoming" ? "expected" : value)
            case "needs_review": selection.none = value == "true"
            case "sort": selection.sort = value
            case "direction": selection.descending = value != "asc"
            case "include_accounts", "exclude_accounts", "include_account_types",
                "exclude_account_types":
                break  // `chosenAccounts` has them
            case "include_voided", "with_category_provenance": break  // there are none to add
            default: throw unsupported(item.name)
            }
        }
        if !statuses.isEmpty { selection.statuses = statuses }
        guard ["date", "amount", "payee", "category", "cleared"].contains(selection.sort) else {
            throw SyntheticRefusal(
                status: 422, sentence: "Rows are not sorted by \(selection.sort).")
        }
        return selection
    }

    /// An account has to match each inclusion filter, and one empty inclusion matches none.
    private func chosenAccounts(
        _ request: APIRequest, _ accounts: [SyntheticLedger.Account]
    ) -> Set<Int>? {
        func values(_ name: String) -> Set<String>? {
            let given = request.query.filter { $0.name == name }.compactMap(\.value)
            return given.isEmpty ? nil : Set(given)
        }
        let filters = ["accounts", "account_types"].map {
            (values("include_\($0)"), values("exclude_\($0)"))
        }
        guard filters.contains(where: { $0.0 != nil || $0.1 != nil }) else { return nil }
        return Set(
            accounts.indices.filter { index in
                let type = accountList.first { $0["id"]?.stringValue == accounts[index].id }?[
                    "type"]?.stringValue
                return zip(filters, [accounts[index].id, type ?? ""]).allSatisfy { filter, value in
                    (filter.0?.contains(value) ?? true) && !(filter.1?.contains(value) ?? false)
                }
            })
    }

    /// Said, because rows that ignore a filter look like a fault of the page.
    private static func unsupported(_ what: String) -> SyntheticRefusal {
        SyntheticRefusal(status: 501, sentence: "Synthetic data does not filter by \(what).")
    }

    private func order(
        _ rows: [SyntheticLedger.Row], _ selection: Selection
    ) -> [SyntheticLedger.Row] {
        if selection.none { return [] }
        let kept = rows.filter { row in
            (selection.account == nil || row.account == selection.account)
                && (selection.accounts?.contains(row.account) ?? true)
                && selection.statuses.contains(row.status)
                && (selection.start.map { row.day >= $0 } ?? true)
                && (selection.end.map { row.day <= $0 } ?? true)
                && (selection.payee.map { row.payee == $0 } ?? true)
                && (selection.category.map {
                    row.category == $0 || row.category.hasPrefix("\($0).")
                }
                    ?? true)
                && selection.words.allSatisfy {
                    row.payee.lowercased().contains($0)
                        || (row.memo ?? "").lowercased().contains($0)
                }
        }
        // `kept` is newest first, and ties stay so in either direction.
        func sorted<Key: Comparable>(by key: (SyntheticLedger.Row) -> Key) -> [SyntheticLedger.Row]
        {
            kept.map { (key($0), $0) }.enumerated().sorted { a, b in
                let (left, right) = (a.element.0, b.element.0)
                if left != right { return selection.descending ? left > right : left < right }
                return a.offset < b.offset
            }.map(\.element.1)
        }
        return switch selection.sort {
        case "amount": sorted(by: \.amount)
        case "payee": sorted { $0.payee.lowercased() }
        case "category": sorted { (categoryNames[$0.category] ?? $0.category).lowercased() }
        // As the server: the rows that are not cleared come first in either direction.
        case "cleared": kept.filter { !$0.cleared } + kept.filter(\.cleared)
        default: selection.descending ? kept : kept.reversed()
        }
    }
}

extension SyntheticLedger.Row {
    fileprivate var status: String { cleared ? "posted" : "expected" }
}

extension APIRequest {
    /// The first value of a query item.
    subscript(name: String) -> String? {
        query.first { $0.name == name }?.value
    }
}

extension JSONValue {
    var stringValue: String? { if case .string(let text) = self { text } else { nil } }
    var elements: [JSONValue] { if case .array(let items) = self { items } else { [] } }

    /// The object with some members replaced.
    func with(_ changes: [String: JSONValue]) -> JSONValue {
        guard case .object(let members) = self else { return self }
        return .object(members.merging(changes) { _, new in new })
    }
}
