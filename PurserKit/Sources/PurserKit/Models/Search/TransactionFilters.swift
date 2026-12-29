import Foundation

/// Everything that decides which rows Transactions lists: a register's filters, and those that
/// only make sense across accounts. The names in `link` are the web's address, so a link reads the
/// same in both.
public struct TransactionFilters: Hashable, Sendable {
    /// The view, the status, the search, the dates and the two toggles, as in one register.
    public var rows: RegisterFilters
    /// One account, by its identifier. Its rows are then seen from its own side.
    public var account: String?
    /// A category's path; its subcategories count too.
    public var category: String?
    /// The payee's exact name.
    public var payee: String?
    /// The accounts and types the list is limited to, or leaves out.
    public var accounts: AccountFilter

    public init(
        rows: RegisterFilters = RegisterFilters(), account: String? = nil,
        category: String? = nil, payee: String? = nil, accounts: AccountFilter = AccountFilter()
    ) {
        self.rows = rows
        self.account = account
        self.category = category
        self.payee = payee
        self.accounts = accounts
    }

    /// Something other than the view narrows the list, or widens it.
    public var isNarrowed: Bool {
        rows.isNarrowed || account != nil || category != nil || payee != nil || !accounts.isEmpty
    }

    /// Nothing but the view is left, which is what Clear All does.
    public var cleared: TransactionFilters {
        TransactionFilters(rows: RegisterFilters(view: rows.view))
    }

    private var scope: [(String, String)] {
        (account.map { [("account", $0)] } ?? []) + accounts.query
    }

    /// The query of `GET /transactions`, and of the selection's total, without order or page.
    public var query: [(String, String)] {
        var query = scope + rows.query(today: nil)
        if let category { query.append(("category", category)) }
        if let payee { query.append(("payee", payee)) }
        return query
    }

    /// The rows that need review in the accounts that are looked at, whatever else is filtered:
    /// one row is asked for, the total is read.
    public var reviewCount: APIRequest {
        .get(
            "/transactions",
            query: scope + [
                ("status", "pending"), ("status", "posted"), ("needs_review", "true"),
                ("limit", "1"),
            ])
    }

    /// A row as this list shows it. With an account chosen the server has signed it already.
    public func shown(_ row: RegisterTransaction) -> RegisterTransaction {
        account == nil ? row.acrossAccounts : row
    }
}

extension TransactionFilters {
    /// Reads the filters from the web's address. A name that is no filter is left out.
    public init(link: [(String, String)]) {
        func value(_ name: String) -> String? { link.first { $0.0 == name }?.1.nonblank }
        var rows = RegisterFilters()
        switch value("status") {
        case "pending": rows.status = .pending
        case "posted": rows.status = .posted
        // `hand_entered` and `expected` are in links made before the views.
        case "unmatched", "hand_entered": rows.view = .notCleared
        case "upcoming", "expected": rows.view = .upcoming
        default: break
        }
        rows.search = value("q") ?? ""
        rows.dates = DayRange(
            start: value("start").flatMap(LedgerDay.init), end: value("end").flatMap(LedgerDay.init)
        )
        rows.needsReview = value("needs_review") == "true"
        rows.showsVoided = value("include_voided") == "true"
        self.init(
            rows: rows, account: value("account"), category: value("category"),
            payee: value("payee"), accounts: AccountFilter(query: link))
    }

    /// The web's address for these filters.
    public var link: [(String, String)] {
        var link: [(String, String)] = []
        func add(_ name: String, _ value: String?) {
            if let value = value?.nonblank { link.append((name, value)) }
        }
        add("q", rows.search)
        add("account", account)
        add("category", category)
        add("payee", payee)
        add("status", status)
        add("start", rows.dates.start?.iso)
        add("end", rows.dates.end?.iso)
        if rows.needsReview { add("needs_review", "true") }
        if rows.showsVoided { add("include_voided", "true") }
        return link + accounts.query
    }

    private var status: String? {
        switch rows.view {
        case .all: rows.status?.rawValue
        case .notCleared: "unmatched"
        case .upcoming: "upcoming"
        }
    }

    /// What a question to the agent says of the list, in the web's names (`agentFilters`).
    public func described(order: RegisterOrder) -> JSONValue {
        var members: [String: JSONValue] = ["status": "all"]
        for (name, value) in link + order.query {
            if name.hasPrefix("include_a") || name.hasPrefix("exclude_a") {
                members[name] = .array((members[name]?.elements ?? []) + [.string(value)])
            } else {
                members[name] = name == "needs_review" ? true : .string(value)
            }
        }
        // The web has no such filter.
        members["include_voided"] = nil
        return .object(members)
    }
}

/// On disk only what names nothing a person looked for: no search, payee or dates.
extension TransactionFilters: Codable {
    private enum CodingKeys: CodingKey {
        case view, status, needsReview, showsVoided, account, category, accounts
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String? {
            try values.decodeIfPresent(String.self, forKey: key)
        }
        let accounts = try values.decodeIfPresent([[String]].self, forKey: .accounts) ?? []
        self.init(
            rows: RegisterFilters(
                view: try text(.view).flatMap(RegisterView.init) ?? .all,
                status: try text(.status).flatMap(RegisterFilters.Status.init),
                needsReview: try values.decodeIfPresent(Bool.self, forKey: .needsReview) ?? false,
                showsVoided: try values.decodeIfPresent(Bool.self, forKey: .showsVoided) ?? false),
            account: try text(.account), category: try text(.category),
            accounts: AccountFilter(
                query: accounts.filter { $0.count == 2 }.map { ($0[0], $0[1]) }))
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(rows.view.rawValue, forKey: .view)
        try values.encodeIfPresent(rows.status?.rawValue, forKey: .status)
        try values.encode(rows.needsReview, forKey: .needsReview)
        try values.encode(rows.showsVoided, forKey: .showsVoided)
        try values.encodeIfPresent(account, forKey: .account)
        try values.encodeIfPresent(category, forKey: .category)
        try values.encode(accounts.query.map { [$0.0, $0.1] }, forKey: .accounts)
    }
}
