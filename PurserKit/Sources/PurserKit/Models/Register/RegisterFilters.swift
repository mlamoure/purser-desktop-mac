import Foundation

/// The three views of a register.
public enum RegisterView: String, CaseIterable, Codable, Sendable {
    case all, notCleared, upcoming

    /// The web's words, as a tab writes them.
    public var title: String {
        switch self {
        case .all: "All Activity"
        case .notCleared: "Not Cleared"
        case .upcoming: "Upcoming"
        }
    }

    /// What it lists. An account without a bank feed is told nothing of a bank.
    public func help(hasFeed: Bool) -> String {
        switch self {
        case .all:
            hasFeed
                ? "Pending and posted transactions, with the entries still waiting for the bank's "
                    + "transaction"
                : "Pending and posted transactions"
        case .notCleared: "Transactions still to clear on this account"
        case .upcoming:
            "Plans: scheduled transactions and entries dated ahead. Not in the balance yet"
        }
    }
}

/// A column the server sorts a register by, and which way.
public struct RegisterOrder: Hashable, Sendable {
    /// The names are the server's.
    public enum Key: String, CaseIterable, Sendable {
        case date, payee, category, amount, cleared

        /// The first click: newest and largest first, words from A, not cleared first.
        public var sortsUpFirst: Bool { self == .payee || self == .category || self == .cleared }
    }

    public var key: Key
    public var ascending: Bool

    public init(_ key: Key = .date, ascending: Bool = false) {
        self.key = key
        self.ascending = ascending
    }

    /// Newest first: what the server answers unasked, and the only order with cursors.
    public var isUsual: Bool { self == RegisterOrder() }

    /// A balance is the one after the row before it, which only date order shows.
    public var showsBalances: Bool { key == .date }

    var query: [(String, String)] {
        isUsual ? [] : [("sort", key.rawValue), ("direction", ascending ? "asc" : "desc")]
    }
}

/// Everything that decides which rows a register lists.
public struct RegisterFilters: Hashable, Codable, Sendable {
    /// Narrows All Activity. The web's Pending and Posted.
    public enum Status: String, CaseIterable, Codable, Sendable { case pending, posted }

    public var view: RegisterView
    public var status: Status?
    /// As typed.
    public var search: String
    public var dates: DayRange
    public var needsReview: Bool
    public var showsVoided: Bool

    public init(
        view: RegisterView = .all, status: Status? = nil, search: String = "",
        dates: DayRange = DayRange(), needsReview: Bool = false, showsVoided: Bool = false
    ) {
        self.view = view
        self.status = status
        self.search = search
        self.dates = dates
        self.needsReview = needsReview
        self.showsVoided = showsVoided
    }

    /// Something other than the view narrows the list, or widens it.
    public var isNarrowed: Bool {
        !searched.isEmpty || !dates.isAny || needsReview || showsVoided || narrowing != nil
    }

    private var searched: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The status filter is All Activity's alone.
    private var narrowing: Status? { view == .all ? status : nil }

    private var statuses: [String] {
        switch view {
        case .all: narrowing.map { [$0.rawValue] } ?? ["pending", "posted", "unmatched"]
        case .notCleared: ["unmatched"]
        case .upcoming: ["upcoming"]
        }
    }

    /// The query of `GET /transactions`, and of the selection's total, without order or page.
    public func query(account: String, today: LedgerDay?) -> [(String, String)] {
        [("account", account)] + query(today: today)
    }

    /// The same for the rows of every account. `today` ends Pending and Posted where it is given.
    func query(today: LedgerDay?) -> [(String, String)] {
        var query = statuses.map { ("status", $0) }
        if needsReview { query.append(("needs_review", "true")) }
        if showsVoided { query.append(("include_voided", "true")) }
        if !searched.isEmpty { query.append(("q", searched)) }
        if let start = dates.start { query.append(("start", start.iso)) }
        // Pending or Posted alone never reach past today.
        var end = dates.end
        if narrowing != nil, let today { end = end.map { min($0, today) } ?? today }
        if let end { query.append(("end", end.iso)) }
        return query
    }

    /// The empty list's sentence, in the web's words.
    public func emptyWords(hasFeed: Bool) -> String {
        if isNarrowed { return "No transactions match." }
        return switch view {
        case .all: "No transactions match."
        case .notCleared:
            hasFeed
                ? "Nothing is waiting for the bank on this account."
                : "Everything on this account is cleared."
        case .upcoming: "Nothing is planned on this account."
        }
    }
}

extension RegisterFilters {
    /// The rows of the account that need review, counted: one row is asked for, the total is read.
    public static func reviewCount(account: String) -> APIRequest {
        .get(
            "/transactions",
            query: [
                ("account", account), ("status", "pending"), ("status", "posted"),
                ("needs_review", "true"), ("limit", "1"),
            ])
    }

    /// The search's syntax, as the search field's menu explains it.
    public static let searchLead =
        "Every part must match. Case, accents and punctuation are ignored."

    public static let searchExamples: [(example: String, meaning: String)] = [
        ("coffee", "payee, bank text or memo contains it"),
        ("whole foods", "both words, anywhere"),
        ("\"whole foods\"", "the exact phrase"),
        ("-refund", "leave out rows that match"),
        ("payee:costco", "only the payee (also desc: for bank text, memo:)"),
        ("account:checking", "account name or path"),
        ("category:dining", "category, with its subcategories"),
        ("amount:>100", "size of the amount (also 42.10, 10..20)"),
        ("is:debit", "money out (is:credit for money in)"),
        ("date:2026-10", "a year, month or day; also 2026-01..2026-03"),
        ("status:pending", "pending, posted, expected or void"),
        ("is:needs-review", "needs review: no category, or a reconciliation adjustment"),
        ("-is:needs-review", "every row that does not need review"),
    ]
}
