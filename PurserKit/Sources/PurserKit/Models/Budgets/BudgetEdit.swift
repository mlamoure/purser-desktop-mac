import Foundation

/// One line of a batch as the server takes it.
public struct BudgetEntry: Hashable, Sendable {
    public enum Months: Hashable, Sendable {
        /// The line keeps the seasonal amounts it has.
        case keep
        /// Twelve amounts, January first, or nil for one amount every month.
        case set([Money?]?)
    }

    public var category: String
    public var period: BudgetPeriod?
    /// Nil ends the line.
    public var amount: Money?
    public var months = Months.keep
    /// Nil for the current period, which the server dates.
    public var from: LedgerDay?

    public init(
        category: String, period: BudgetPeriod? = nil, amount: Money?, months: Months = .keep,
        from: LedgerDay? = nil
    ) {
        self.category = category
        self.period = period
        self.amount = amount
        self.months = months
        self.from = from
    }

    public var json: JSONValue {
        var members: [String: JSONValue] = [
            "category": .string(category), "remove": .bool(amount == nil),
        ]
        if let period { members["period"] = .string(period.rawValue) }
        if let amount { members["amount"] = .string(amount.string) }
        if let from { members["effective_from"] = .string(from.iso) }
        if case .set(let months) = months {
            members["month_amounts"] =
                months.map { .array($0.map { $0.map { .string($0.string) } ?? .null }) } ?? .null
        }
        return .object(members)
    }
}

/// A change of one line's amount, as it is sent.
public struct BudgetEdit: Hashable, Sendable {
    public let entries: [BudgetEntry]

    /// Sets a line's amount, and its seasonal amounts unless they are kept.
    ///
    /// From the period on screen that is one version. From the budget's start it is every version
    /// up to the one that counts now, back to where the line last changed between monthly and
    /// yearly; changes that are dated later stay.
    public init(
        _ target: BudgetTarget, amount: Money, months: BudgetEntry.Months = .keep,
        in view: BudgetView
    ) {
        let months = target.period == .monthly ? months : .keep
        let entry = BudgetEntry(
            category: target.category, amount: amount, months: months,
            from: view.effective(target.period))
        entries =
            view.applyFrom == .start
            ? Self.restated(target, entry, startsOn: view.startsOn) : [entry]
    }

    /// Whether the line has every one of these amounts already.
    public func changesNothing(of target: BudgetTarget, in view: BudgetView) -> Bool {
        entries.allSatisfy { entry in
            let day = entry.from ?? view.serverDay(for: target)
            guard let now = target.version(on: day), now.amount == entry.amount,
                view.applyFrom == .period || now.effectiveFrom == day
            else { return false }
            return entry.months == .keep || entry.months == .set(now.monthAmounts)
        }
    }

    private static func restated(
        _ target: BudgetTarget, _ entry: BudgetEntry, startsOn: LedgerDay
    ) -> [BudgetEntry] {
        let upTo = target.versions.filter { $0.effectiveFrom <= target.now.effectiveFrom }
        let start = (upTo.lastIndex { $0.period != target.period }).map { $0 + 1 } ?? 0
        let run = upTo[start...].filter { $0.amount != nil }
        var entry = entry
        entry.period = target.period
        var entries = run.map { version in
            var change = entry
            change.from = version.effectiveFrom
            return change
        }
        let first = BudgetView.firstDay(target.period, startsOn: startsOn)
        if start == 0, let oldest = run.first, oldest.effectiveFrom > first {
            var initial = entry
            initial.from = first
            // A new first version has nothing to keep: it starts with the seasonal amounts of the
            // version after it.
            if entry.months == .keep, let months = oldest.monthAmounts {
                initial.months = .set(months)
            }
            entries.insert(initial, at: 0)
        }
        if entries.isEmpty {
            entry.from = first
            entries = [entry]
        }
        return entries
    }
}

/// Taking a line out of a budget.
public struct BudgetRemoval: Hashable, Sendable {
    public let entry: BudgetEntry
    /// The first year without it, for a yearly line that ends in the current period or later.
    private let when: String

    public init(
        _ target: BudgetTarget, nextYear: Bool = false, in view: BudgetView, values: Values
    ) {
        var from = view.effective(target.period)
        let day = from ?? view.today
        switch (view.applyFrom, target.period) {
        case (.start, _): when = "? It goes from every month."
        case (_, .monthly):
            when = " from \(values.month(day)) on? Earlier months keep it."
        case (_, .yearly) where nextYear:
            from = day.yearStart.adding(months: 12)
            when = " from \(day.year + 1) on? It keeps its \(day.year) target."
        case (_, .yearly):
            when =
                " from \(day.year) on? Its \(day.year) target goes too; earlier years keep theirs."
        }
        entry = BudgetEntry(category: target.category, amount: nil, from: from)
    }

    /// `Remove Groceries from this budget from December 2026 on?`, and what stays.
    public func question(_ name: String) -> (title: String, detail: String) {
        let words = "Remove \(name) from this budget\(when)"
        let end = words.range(of: "? ").map { words.index(after: $0.lowerBound) } ?? words.endIndex
        return (
            String(words[..<end]),
            words[end...].trimmingCharacters(in: .whitespaces)
        )
    }
}

extension BudgetView {
    /// The day the server gives a change without one: this month, or January 1 of this year, but
    /// not before the budget starts, nor before a line that has yet to start.
    func serverDay(for target: BudgetTarget) -> LedgerDay {
        let now = target.period == .yearly ? today.yearStart : today.monthStart
        let day = max(now, Self.firstDay(target.period, startsOn: startsOn))
        guard target.version(on: day) == nil, let first = target.versions.first else { return day }
        return first.effectiveFrom
    }

    /// The year in which a removed yearly line would lose its target, when a person can also keep
    /// that and end it the year after.
    public func removalYear(_ target: BudgetTarget) -> Int? {
        guard target.period == .yearly, applyFrom == .period else { return nil }
        return (effective(.yearly) ?? today).year
    }
}
