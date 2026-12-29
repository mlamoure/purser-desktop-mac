import PurserAPI

/// What a sync fetched again for accounts that came back from an outage, or why it could not yet.
public struct GapRepair: Hashable, Sendable {
    public enum Postponed: Hashable, Sendable {
        /// The day's fetches are used up.
        case budget
        case failed
    }

    /// The accounts, by path.
    public let accounts: [String]
    public let start: LedgerDay
    public let end: LedgerDay
    public let imported: Int
    /// The bank gives no rows from before this day.
    public let unreachableBefore: LedgerDay?
    public let postponed: Postponed?

    /// Nil when it says nothing a person could read: no days.
    init?(_ repair: Components.Schemas.GapRepairOut) {
        guard let start = LedgerDay(repair.start), let end = LedgerDay(repair.end) else {
            return nil
        }
        accounts = repair.accounts
        self.start = start
        self.end = end
        imported = repair.imported ?? 0
        unreachableBefore = repair.unreachableBefore.flatMap(LedgerDay.init)
        postponed = repair.deferred.map { $0.value1 == .rateBudget ? .budget : .failed }
    }

    /// The web's note. `name` gives an account's name for its path.
    public func words(_ values: Values, name: (String) -> String) -> String {
        let accounts = accounts.map(name).joined(separator: ", ")
        let days = "\(values.day(start)) to \(values.day(end))"
        if let postponed {
            let why =
                postponed == .budget ? "today's fetch budget is spent" : "the fetch failed"
            return "\(accounts) came back from an outage; re-fetching \(days) is postponed "
                + "(\(why)) and runs on the next sync."
        }
        let words =
            "Recovered from an outage: re-fetched \(days) for \(accounts), "
            + "\(values.count(imported, "transaction", "transactions")) imported."
        guard let unreachableBefore else { return words }
        return words + " Rows before \(values.day(unreachableBefore)) are beyond the bank's reach; "
            + "import them from a QIF or CSV file."
    }
}
