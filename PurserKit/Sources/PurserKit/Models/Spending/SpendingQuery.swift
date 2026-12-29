import Foundation

/// What Spending shows, as the web's address has it.
public struct SpendingQuery: Hashable, Sendable {
    public var period = SpendingPeriod.thisMonth
    public var view = SpendingView.categories
    /// The category the month chart is narrowed to, by its path. Nil for all spending.
    public var category: String?
    /// The accounts whose transactions count.
    public var accounts = AccountFilter()

    public init(
        period: SpendingPeriod = .thisMonth, view: SpendingView = .categories,
        category: String? = nil, accounts: AccountFilter = AccountFilter()
    ) {
        self.period = period
        self.view = view
        self.category = category
        self.accounts = accounts
    }

    /// Reads it from the web's address. A name that is none of its is left out.
    public init(link: [(String, String)]) {
        func value(_ name: String) -> String? {
            link.first { $0.0 == name && !$0.1.isEmpty }?.1
        }
        self.init(
            period: SpendingPeriod(
                webName: value("period"), start: value("start"), end: value("end")),
            view: value("view").flatMap(SpendingView.init) ?? .categories,
            category: value("chart"), accounts: AccountFilter(query: link))
    }

    /// The web's address for it. What the page opens with anyway is not in it.
    public var link: [(String, String)] {
        var link: [(String, String)] = []
        if period != .thisMonth { link.append(("period", period.webName)) }
        if case .custom(let start, let end) = period {
            link += [("start", start.iso), ("end", end.iso)]
        }
        if let category { link.append(("chart", category)) }
        if view != .categories { link.append(("view", view.rawValue)) }
        return link + accounts.query
    }

    /// The same for a question to the agent: a name with several values has them in a list.
    public var described: JSONValue {
        var members: [String: JSONValue] = [:]
        for (name, value) in link {
            if name.hasPrefix("include_") || name.hasPrefix("exclude_") {
                members[name] = .array((members[name]?.elements ?? []) + [.string(value)])
            } else {
                members[name] = .string(value)
            }
        }
        return .object(members)
    }
}

/// Where it went: by category or by payee.
public enum SpendingView: String, CaseIterable, Sendable {
    case categories, payees

    public var title: String {
        switch self {
        case .categories: "Categories"
        case .payees: "Payees"
        }
    }
}

extension SpendingQuery: Codable {
    public init(from decoder: any Decoder) throws {
        let pairs = try decoder.singleValueContainer().decode([[String]].self)
        self.init(link: pairs.filter { $0.count == 2 }.map { ($0[0], $0[1]) })
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(link.map { [$0.0, $0.1] })
    }
}

extension Route {
    /// Spending as `query` asks. As it opens anyway it is the page itself.
    public static func spending(matching query: SpendingQuery) -> Route {
        query == SpendingQuery() ? .spending : .spendingMatching(query)
    }

    /// Spending of this month with a category's row selected and its months in the chart.
    public static func spending(category path: String) -> Route {
        .spending(matching: SpendingQuery(category: path))
    }
}
