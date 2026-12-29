/// The web app's words for what a chart shows. Every figure in them is one the read sent.
extension Values {
    /// `3m` as a button: "3M".
    public func chartRange(_ range: String) -> String { choice(.chartRange, range) }

    /// `3m` in words: "Past 3 months".
    public func chartRangeInWords(_ range: String) -> String { choice(.chartRangeInWords, range) }

    /// A length of forecast as a button: "Off", "30d", "1Y".
    public func forecastLength(_ days: Int?) -> String {
        switch days {
        case nil: "Off"
        case 365: "1Y"
        case let days?: "\(days)d"
        }
    }

    /// The same in words, for a menu: "Off", "Next 30 days", "Next year".
    public func forecastLengthInWords(_ days: Int?) -> String {
        switch days {
        case nil: "Off"
        case 365: "Next year"
        case let days?: "Next \(count(days, "day", "days"))"
        }
    }

    /// The windows to offer of those the read lists, shortest first. One is no choice.
    static func offeredRanges(_ ranges: [String]) -> [String] {
        let ladder = ["1m", "3m", "6m", "ytd", "1y", "5y", "10y", "all"]
        let offered = ladder.filter(ranges.contains)
        return offered.count > 1 ? offered : []
    }

    /// A percent of change with its sign, without trailing zeros: "+18.7%".
    func signedPercent(_ percent: Money) -> String {
        let places = [0, 1].first { percent.rounded(to: $0) == percent.rounded(to: 2) } ?? 2
        let text = self.percent(percent.string, places: places)
        return percent.isNegative || percent.isZero ? text : "+" + text
    }

    /// The minus sign of typography, as beside an estimate.
    func eventAmount(_ event: BalanceRead.Event, currency: String) -> String {
        event.isEstimate
            ? estimate(event.amount, currency: currency, sign: .always)
            : money(event.amount, currency: currency, sign: .always)
                .replacingOccurrences(of: "-", with: "\u{2212}")
    }

    func alert(_ alert: BalanceRead.Alert, limit: Money?, currency: String) -> String? {
        let when = day(alert.date)
        let past =
            (alert.threshold ?? (alert.kind == .overLimit ? limit : nil))
            .map { threshold($0, currency: currency) + " " } ?? ""
        return switch (alert.kind, alert.opening) {
        case (.belowZero, true): "Is below zero now."
        case (.belowZero, false): "Falls below zero on \(when)."
        case (.belowMinimum, true): "Is below your \(past)minimum now."
        case (.belowMinimum, false): "Falls below your \(past)minimum on \(when)."
        case (.overLimit, true): "Is over your \(past)limit now."
        case (.overLimit, false): "Goes over your \(past)limit on \(when)."
        case (.other, _): nil
        }
    }

    /// When a change of net worth happened: "in the past 3 months", "since Dec 15, 2016".
    func changePhrase(_ range: String, from start: LedgerDay) -> String {
        switch range {
        case "1m": "in the past month"
        case "3m": "in the past 3 months"
        case "6m": "in the past 6 months"
        case "ytd": "this year"
        case "1y": "in the past year"
        case "5y": "in the past 5 years"
        case "10y": "in the past 10 years"
        default: "since \(day(start))"
        }
    }
}

extension Money {
    /// The tone of a change where up is good.
    var gainTone: ChartTone { isZero ? .secondary : isNegative ? .negative : .positive }

    /// The tone of a signed amount.
    var amountTone: ChartTone { isZero ? .plain : isNegative ? .negative : .positive }
}
