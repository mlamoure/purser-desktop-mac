/// `GET /spending/summary`: totals by month, category or payee.
struct SpendingSummary: Decodable, Equatable, Sendable {
    struct Group: Decodable, Equatable, Sendable {
        let key: String
        let name: String
        let hasChildren: Bool
        let total: Money

        enum CodingKeys: String, CodingKey {
            case key, name, total
            case hasChildren = "has_children"
        }
    }

    let groups: [Group]
    let grandTotal: Money
    /// How many there are, listed or not.
    let groupCount: Int
    let isTruncated: Bool

    enum CodingKeys: String, CodingKey {
        case groups
        case grandTotal = "grand_total"
        case groupCount = "group_count"
        case isTruncated = "truncated"
    }

    /// Where every expense category is.
    static let expenses = "expenses"
    /// The group of transactions without a payee.
    static let noPayee = "(none)"
    static let mostPayees = 50
    static let mostGroups = 200
}

/// The days and accounts an answer is about.
struct SpendingScope: Hashable, Sendable {
    let range: SpendingRange
    let accounts: AccountFilter
}

extension APIRequest {
    private static func summary(
        _ grouping: String, _ start: LedgerDay, _ end: LedgerDay, limit: Int,
        _ accounts: AccountFilter, _ more: [(String, String)] = []
    ) -> APIRequest {
        .get(
            "/spending/summary",
            query: [
                ("group_by", grouping), ("start", start.iso), ("end", end.iso),
                ("limit", String(limit)),
            ] + more + accounts.query)
    }

    /// The figures and the categories, against the period before.
    static func spending(_ scope: SpendingScope) -> APIRequest {
        let previous = scope.range.previous.map {
            [("previous_start", $0.lowerBound.iso), ("previous_end", $0.upperBound.iso)]
        }
        return .get(
            "/charts/spending",
            query: [
                ("start", scope.range.start.iso), ("end", scope.range.end.iso),
                ("limit", String(SpendingSummary.mostGroups)),
            ] + (previous ?? []) + scope.accounts.query)
    }

    static func months(
        _ months: [LedgerDay], through end: LedgerDay, of category: String?,
        _ accounts: AccountFilter
    ) -> APIRequest {
        summary(
            "month", months.first ?? end.monthStart, end, limit: months.count, accounts,
            [("category", category ?? SpendingSummary.expenses)])
    }

    /// The categories with spending in those days, or those right under `parent`.
    static func categories(
        from start: LedgerDay, through end: LedgerDay, under parent: String? = nil,
        _ accounts: AccountFilter
    ) -> APIRequest {
        summary(
            "category", start, end, limit: SpendingSummary.mostGroups, accounts,
            [("rollup", "true")] + (parent.map { [("category", $0)] } ?? []))
    }

    static func payees(
        from start: LedgerDay, through end: LedgerDay, limit: Int, _ accounts: AccountFilter
    ) -> APIRequest {
        summary("payee", start, end, limit: limit, accounts)
    }

    /// Whether anything was ever spent on a category.
    static let anySpending = APIRequest.get(
        "/spending/summary",
        query: [("group_by", "category"), ("rollup", "true"), ("limit", "1")])
}
