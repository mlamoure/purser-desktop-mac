import Foundation

/// The line of balances above a register, in the web's words (`BalanceSummary.tsx`). Every figure
/// is the server's but the credit remaining, which the web adds up itself and so does this.
public struct BalanceSummary: Hashable, Sendable {
    /// A label with its value, in a balance's popover.
    public struct Line: Hashable, Sendable {
        public let label: String
        public let value: String
    }

    public enum Verdict: Hashable, Sendable {
        /// `3 not cleared · -$42.10`: opens Not Cleared.
        case notCleared(String)
        case same
        case notCompared
        case difference(String)

        public var words: String {
            switch self {
            case .notCleared(let words), .difference(let words): words
            case .same: "Same"
            case .notCompared: "not compared"
            }
        }
    }

    public struct Online: Hashable, Sendable {
        /// Nil for a card whose bank reports only its available credit.
        public let balance: String?
        /// `as of Dec 12, 3 days ago`
        public let asOf: String?
        public let isStale: Bool
        public let lines: [Line]
    }

    public let label: String
    public let balance: String
    /// `cash $150.00 + holdings $800.00`
    public let detail: String?
    /// Credit remaining, or how far the card is over its limit.
    public let credit: String?
    public let isOverLimit: Bool
    /// What the balance is made of. Empty when the server sent no figures.
    public let lines: [Line]
    public private(set) var verdict: Verdict?
    /// `Difference $12.00`, beside a verdict that explains only a part.
    public private(set) var difference: String?
    public let online: Online?
    /// Why there is no balance to compare with.
    public let unavailable: String?

    /// The note under the popover's lines.
    public static let note = "Transactions dated after today are not counted."

    public init(_ account: RegisterAccount, values: Values, today: LedgerDay?) {
        let currency = account.currency
        // The server keeps four places, and a part of a cent can be the whole difference.
        func money(_ money: Money?) -> String { values.nonzeroMoney(money, currency: currency) }
        let snapshot = account.snapshot
        // Without a connection the figures are the Not Cleared view's: nothing is compared.
        let figures = snapshot?.status == "not_connected" ? nil : account.figures
        let own = figures?.purserBalance ?? account.todayBalance ?? account.balance
        let comparison = snapshot?.comparison
        balance = money(own)
        if let cash = comparison?.cashBalance, let holdings = comparison?.holdingsValue {
            label = "Purser balance at the bank's values"
            detail = "cash \(money(cash)) + holdings \(money(holdings))"
        } else {
            label = "Purser balance"
            let asOf = account.balanceAsOf.map { " as of \(values.day($0))" } ?? ""
            detail =
                account.balanceMethod == "postings+holdings"
                ? "cash \(money(account.postingsBalance)) + holdings\(asOf)" : nil
        }
        (credit, isOverLimit) = Self.credit(account, balance: own, values: values)
        lines = figures.map { Self.lines($0, balance: money(own), money: money) } ?? []

        let report = comparison == nil ? nil : snapshot?.balance
        online = snapshot.flatMap {
            Self.online($0, report: report, account: account, values: values, today: today)
        }
        unavailable =
            online == nil ? snapshot.flatMap { Self.reason($0, hasFigures: figures != nil) } : nil
        if report != nil, let comparison {
            (verdict, difference) = Self.compare(
                comparison, isStale: snapshot?.isStale ?? false, currency: currency, values: values)
        }
    }

    private static func credit(
        _ account: RegisterAccount, balance: Money?, values: Values
    ) -> (words: String?, isOver: Bool) {
        guard account.type == "credit_card", let limit = account.creditLimit, let balance,
            // Exact: both are decimal strings of at most four places.
            let remaining = Money("\(limit.decimal + balance.decimal)")
        else { return (nil, false) }
        let currency = account.currency
        if remaining.isNegative {
            let over = values.nonzeroMoney(remaining, currency: currency, sign: .never)
            return ("\(over) over your limit", true)
        }
        let left = values.nonzeroMoney(remaining, currency: currency)
        return ("Credit remaining \(left) of \(values.threshold(limit, currency: currency))", false)
    }

    private static func lines(
        _ figures: BankSnapshot.Figures, balance: String, money: (Money?) -> String
    ) -> [Line] {
        var lines = [Line(label: "Cleared", value: money(figures.clearedBalance))]
        if figures.pendingCount > 0 {
            lines.append(Line(label: "Pending at the bank", value: money(figures.pendingTotal)))
        }
        lines.append(
            Line(
                label: "Not cleared · \(figures.unclearedCount)",
                value: money(figures.unclearedTotal)))
        lines.append(Line(label: "Purser balance", value: balance))
        if let cash = figures.cashBalance, let holdings = figures.holdingsValue {
            lines.append(Line(label: "Cash", value: money(cash)))
            lines.append(Line(label: "Holdings at the bank's values", value: money(holdings)))
        }
        return lines
    }

    private static func online(
        _ snapshot: BankSnapshot, report: Money?, account: RegisterAccount, values: Values,
        today: LedgerDay?
    ) -> Online? {
        let isCard = account.type == "credit_card"
        guard report != nil || (isCard && snapshot.availableBalance != nil) else { return nil }
        let balance = report.map { values.nonzeroMoney($0, currency: account.currency) }
        var lines: [Line] = []
        if let balance { lines.append(Line(label: "The bank reported", value: balance)) }
        var asOf: String?
        if let day = snapshot.day {
            lines.append(Line(label: "As of", value: values.day(day)))
            let short = values.day(day, today.map { .inYear(of: $0) } ?? .medium)
            let age = snapshot.isStale ? snapshot.ageDays : nil
            asOf =
                "as of \(short)"
                + (age.map { ", \(values.count($0, "day", "days")) ago" } ?? "")
        }
        if let available = snapshot.availableBalance {
            lines.append(
                Line(
                    label: isCard ? "Available credit (from the bank)" : "Available balance",
                    value: values.nonzeroMoney(
                        available,
                        currency: isCard ? snapshot.currency ?? account.currency : account.currency)
                ))
        }
        return Online(balance: balance, asOf: asOf, isStale: snapshot.isStale, lines: lines)
    }

    private static func reason(_ snapshot: BankSnapshot, hasFigures: Bool) -> String? {
        switch snapshot.comparisonUnavailable {
        case "not_connected", "account_closed", "connection_disabled": nil
        case "no_bank_balance": "The bank sent no balance to compare"
        case .some: "No comparison available"
        case nil: hasFigures ? "The bank sent no balance to compare" : nil
        }
    }

    private static func compare(
        _ figures: BankSnapshot.Figures, isStale: Bool, currency: String, values: Values
    ) -> (Verdict?, String?) {
        if isStale { return (.notCompared, nil) }
        guard let difference = figures.difference, !difference.isZero else {
            return (figures.notClearedCount == 0 ? .same : nil, nil)
        }
        let waiting = figures.notClearedTotal
        let rest = figures.unexplained
        let hasRest = rest.map { !$0.isZero } ?? false
        // Two parts that pull against each other are read with their signs.
        let offsets =
            (!waiting.isZero && waiting.isNegative != difference.isNegative)
            || (hasRest && rest?.isNegative != difference.isNegative)
        let words =
            hasRest
            ? "Difference "
                + values.nonzeroMoney(
                    difference, currency: currency, sign: offsets ? .always : .automatic) : nil
        guard !waiting.isZero else { return (words.map(Verdict.difference), nil) }
        let total = values.nonzeroMoney(waiting, currency: currency)
        return (.notCleared("\(figures.notClearedCount) not cleared · \(total)"), words)
    }
}

extension RegisterAccount {
    /// Whether the balances are shown as a comparison. An account without a connection has none,
    /// but a card there still says its credit.
    public var comparesBalances: Bool {
        (hasFeed && figures != nil) || todayBalance != nil
    }

    /// The facts under the account's name: its type, where its transactions come from, and what is
    /// set on it. Only what is set.
    public func facts(values: Values, lastSync: AppSession.BankSync, now: Date) -> [String] {
        heading(values: values, lastSync: lastSync, now: now) + settings(values: values)
    }

    /// What it is, and where its transactions come from: the line under the window's title.
    public func heading(values: Values, lastSync: AppSession.BankSync, now: Date) -> [String] {
        var facts = [values.choice(.accountType, type)]
        if type == "brokerage" {
            facts = [investmentKind, taxTreatment].enumerated().compactMap { index, code in
                code.map { values.choice(index == 0 ? .investmentKind : .taxTreatment, $0) }
            }
            if facts.isEmpty { facts = [values.choice(.accountType, type)] }
        }
        if isClosed { facts.append("Closed") }
        if isHidden { facts.append("Hidden") }
        if let feedProvider {
            let provider = values.choice(.bankProvider, feedProvider)
            switch lastSync {
            case .last(let moment):
                facts.append("\(provider), synced \(values.relative(moment, now: now))")
            case .never: facts.append("\(provider), not synced yet")
            case .none: facts.append(provider)
            }
        } else {
            facts.append("Entered by hand")
        }
        return facts
    }

    /// What is set on it.
    public func settings(values: Values) -> [String] {
        var facts: [String] = []
        if type == "brokerage", holdingsSource == "manual" {
            facts.append("Holdings entered in Purser")
        }
        if ["checking", "savings", "cash"].contains(type), let minimumBalance {
            let floor = values.money(minimumBalance, currency: currency)
            facts.append("Minimum balance \(floor)")
        }
        if type == "credit_card", let statementCloseDay {
            facts.append("Statement closes day \(statementCloseDay)")
        }
        return facts
    }

    /// The Not Cleared view's note. Nil when there is nothing to explain.
    public var notClearedNote: String? {
        guard let figures else { return nil }
        if !hasFeed {
            return figures.notClearedCount == 0
                ? nil : "In Purser and not marked cleared yet."
        }
        return figures.notClearedCount > figures.unclearedCount
            ? "In Purser today, still to clear. The online balance leaves out transactions pending "
                + "at the bank."
            : "In Purser today, not yet seen by the online sync. Each one clears by itself when the "
                + "bank's transaction arrives."
    }

    /// `3 transactions` with what they add up to. A narrowed list still says the account's.
    public func notClearedTotal(isNarrowed: Bool, values: Values) -> (words: String, total: String)?
    {
        guard let figures, figures.notClearedCount > 0 else { return nil }
        let count = values.count(figures.notClearedCount, "transaction", "transactions")
        return (
            isNarrowed ? "\(count) on this account" : count,
            values.nonzeroMoney(figures.notClearedTotal, currency: currency)
        )
    }
}
