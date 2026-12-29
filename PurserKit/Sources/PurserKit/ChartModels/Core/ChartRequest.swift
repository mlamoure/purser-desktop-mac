/// One chart to ask the server for.
public enum ChartRequest: Hashable, Sendable {
    /// `history` is a window such as `3m`, or nil for the forecast alone; `forecast` is in days, or
    /// nil for none. The server refuses a request for neither.
    case balance(account: String, history: String?, forecast: Int?)
    /// `range` nil: the window the server chooses.
    case netWorth(range: String?)
    /// The largest `limit` categories, and what each changed since `previous`.
    case spending(
        start: LedgerDay, end: LedgerDay, previous: ClosedRange<LedgerDay>?, limit: Int)
    /// `id` may be `active`. `period` is `2026-12` or `2026`, or nil for the current month.
    case budget(id: String, period: String?)

    public var request: APIRequest {
        switch self {
        case .balance(let account, let history, let forecast):
            .get(
                "/accounts/\(account)/charts/balance",
                query: [("history", history ?? "off")]
                    + (forecast.map { [("forecast", String($0))] } ?? []))
        case .netWorth(let range):
            .get("/charts/net-worth", query: range.map { [("range", $0)] } ?? [])
        case .spending(let start, let end, let previous, let limit):
            .get(
                "/charts/spending",
                query: [("start", start.iso), ("end", end.iso), ("limit", String(limit))]
                    + (previous.map {
                        [
                            ("previous_start", $0.lowerBound.iso),
                            ("previous_end", $0.upperBound.iso),
                        ]
                    } ?? []))
        case .budget(let id, let period):
            .get("/budgets/\(id)/charts/actual", query: period.map { [("period", $0)] } ?? [])
        }
    }
}

extension ChartRequest {
    /// The forecast lengths a balance chart offers, in days. Nil is none.
    public static let forecastLengths: [Int?] = [nil, 30, 90, 365]

    /// Where an account's chart opens: an account that money moves through, and a card, at 3 months
    /// back and 30 days ahead, any other at a year without a forecast. A closed account has none.
    public static func opening(account: String, type: String, isClosed: Bool) -> ChartRequest {
        let moves = ["checking", "savings", "cash", "credit_card"].contains(type)
        return .balance(
            account: account, history: moves ? "3m" : "1y",
            forecast: moves && !isClosed ? 30 : nil)
    }

    /// The month so far, with its five largest categories.
    public static func spendingThisMonth(today: LedgerDay) -> ChartRequest {
        .spending(start: today.monthStart, end: today, previous: nil, limit: 5)
    }

    /// The history window, on a chart that has one.
    public var history: String? {
        get {
            switch self {
            case .balance(_, let history, _): history
            case .netWorth(let range): range
            case .spending, .budget: nil
            }
        }
        set {
            switch self {
            case .balance(let account, _, let forecast):
                // One of the two is always asked for.
                self = .balance(
                    account: account, history: newValue ?? (forecast == nil ? "3m" : nil),
                    forecast: forecast)
            case .netWorth: self = .netWorth(range: newValue)
            case .spending, .budget: break
            }
        }
    }

    /// The days ahead, on a balance chart.
    public var forecast: Int? {
        get {
            if case .balance(_, _, let forecast) = self { forecast } else { nil }
        }
        set {
            guard case .balance(let account, let history, _) = self else { return }
            self = .balance(
                account: account, history: history ?? (newValue == nil ? "3m" : nil),
                forecast: newValue)
        }
    }
}

/// What a day or a bar of a chart opens. The page decides where.
public enum ChartTarget: Hashable, Sendable {
    case day(LedgerDay)
    case category(String)
}
