import Foundation

// A route as an address of the web app, with the names the web gives its parameters.

extension Route {
    /// The page's path in the web app, which is how a request says where it was asked. The server
    /// takes no query in it.
    public var webPage: String {
        func escaped(_ part: String) -> String {
            part.addingPercentEncoding(withAllowedCharacters: Self.plain) ?? part
        }
        return switch self {
        case .overview: "/"
        case .attention, .attentionItem: "/needs-attention"
        case .transactions, .transactionsMatching: "/transactions"
        case .selection: "/selection"
        case .spending, .spendingMatching: "/spending"
        case .bills, .schedule, .editSchedule: "/schedules"
        case .budgets, .budget: "/budgets"
        case .investments: "/investments"
        case .accounts: "/accounts"
        case .account(let id, _), .register(let id, _, _): "/accounts/\(escaped(id))"
        case .holding(let account, let symbol):
            "/accounts/\(escaped(account))/holdings/\(escaped(symbol))"
        }
    }

    /// The page's address in the web app, with what it opens at.
    public var webPath: String {
        let query = webQuery.map { name, value in
            "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: Self.plain) ?? value)"
        }
        return query.isEmpty ? webPage : "\(webPage)?\(query.joined(separator: "&"))"
    }

    private static let plain = CharacterSet.alphanumerics.union(["-", "_", "."])

    private var webQuery: [(name: String, value: String)] {
        func given(_ query: [(String, String?)]) -> [(name: String, value: String)] {
            query.compactMap { name, value in value.map { (name, $0) } }
        }
        switch self {
        case .account(_, let transaction): return given([("transaction", transaction)])
        case .attentionItem(let type, let item): return given([("type", type), ("card", item)])
        case .transactionsMatching(let filters): return filters.link.map { ($0.0, $0.1) }
        case .spendingMatching(let query): return query.link.map { ($0.0, $0.1) }
        case .selection(let selection): return selection.link.map { ($0.0, $0.1) }
        case .schedule(let id, let occurrence):
            return given([("schedule", id), ("occurrence", occurrence)])
        case .editSchedule(let id): return [("edit", id)]
        case .budget(let link):
            return given([("budget_id", link.budget), ("period", link.period?.text)])
        case .register(_, let filters, let forecast):
            let status: String? =
                switch filters.view {
                case .all: filters.status?.rawValue
                case .notCleared: "unmatched"
                case .upcoming: "upcoming"
                }
            return given([
                ("status", status), ("needs_review", filters.needsReview ? "true" : nil),
                ("include_voided", filters.showsVoided ? "true" : nil),
                ("q", filters.search.isEmpty ? nil : filters.search),
                ("start", filters.dates.start?.iso), ("end", filters.dates.end?.iso),
                ("forecast", forecast.map { $0 == 0 ? "off" : "\($0)" }),
            ])
        default: return []
        }
    }

    /// The page a saved address names. Nil for one this app does not have.
    public init?(webPath: String) {
        let parts = webPath.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        var address = URLComponents()
        if parts.count > 1 {
            // The web writes a space as "+".
            address.percentEncodedQuery = parts[1].replacingOccurrences(of: "+", with: "%20")
        }
        self.init(
            webPath: parts.first.map(String.init) ?? "",
            query: (address.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    /// The same from a path and its parameters. One this app does not know is left out.
    init?(webPath path: String, query: [(name: String, value: String)]) {
        func value(_ name: String) -> String? {
            query.first { $0.name == name && !$0.value.isEmpty }?.value
        }
        if let page = Self.pages.first(where: { $0.webPage == path }) {
            self = page
            switch page {
            case .bills:
                if let id = value("edit") {
                    self = .editSchedule(id)
                } else if let id = value("schedule") {
                    self = .schedule(id, occurrence: value("occurrence"))
                }
            case .attention:
                if let type = value("type") {
                    self = .attentionItem(type: type, item: value("card"))
                }
            case .transactions:
                self = .transactions(
                    matching: TransactionFilters(link: query.map { ($0.name, $0.value) }))
            case .budgets:
                let link = BudgetLink(
                    budget: value("budget_id"),
                    period: value("period").flatMap(BudgetLink.Period.init))
                if link != BudgetLink() { self = .budget(link) }
            case .spending:
                self = .spending(
                    matching: SpendingQuery(link: query.map { ($0.name, $0.value) }))
            default: break
            }
            return
        }
        if path == "/selection" {
            self = .selection(TransactionSelection(link: query.map { ($0.name, $0.value) }))
            return
        }
        guard path.hasPrefix("/") else { return nil }
        let parts = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.removingPercentEncoding ?? "" }
        guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }), parts[0] == "accounts"
        else { return nil }
        switch parts.count {
        case 2: self = Self.register(parts[1], query)
        case 4 where parts[2] == "holdings": self = .holding(account: parts[1], symbol: parts[3])
        default: return nil
        }
    }

    private static func register(_ account: String, _ query: [(name: String, value: String)])
        -> Route
    {
        var filters = RegisterFilters()
        var forecast: Int?
        for (name, value) in query {
            switch (name, value) {
            // A row is shown in the view that has it, whatever else is asked for.
            case ("transaction", _) where !value.isEmpty:
                return .account(account, transaction: value)
            case ("status", "unmatched"), ("status", "hand_entered"): filters.view = .notCleared
            case ("status", "upcoming"), ("status", "expected"): filters.view = .upcoming
            case ("status", _): filters.status = RegisterFilters.Status(rawValue: value)
            case ("needs_review", "true"): filters.needsReview = true
            case ("include_voided", "true"): filters.showsVoided = true
            case ("q", _): filters.search = value
            case ("start", _): filters.dates.start = LedgerDay(value)
            case ("end", _): filters.dates.end = LedgerDay(value)
            case ("forecast", _):
                let days = value == "off" ? 0 : Int(value)
                forecast =
                    ChartRequest.forecastLengths.contains(days == 0 ? nil : days ?? -1)
                    ? days : nil
            default: break
            }
        }
        return filters == RegisterFilters() && forecast == nil
            ? .account(account, transaction: nil)
            : .register(account, filters, forecast: forecast)
    }

    /// The filters of a page as a request keeps them.
    static func query(_ filters: JSONValue?) -> [(name: String, value: String)] {
        guard case .object(let members)? = filters else { return [] }
        return members.sorted { $0.key < $1.key }.flatMap {
            name, value -> [(name: String, value: String)] in
            switch value {
            case .string(let text): [(name, text)]
            case .bool(true): [(name, "true")]
            case .array(let values):
                values.compactMap(\.stringValue).map { (name: name, value: $0) }
            default: []
            }
        }
    }
}
