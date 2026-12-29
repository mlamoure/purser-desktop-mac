/// What a register's rows need beside themselves to be written: the account they are seen from,
/// the names of paths and the Mac's formats.
public struct RegisterContext: Sendable {
    public var accountPath: String
    public var currency: String
    /// The account has a bank connection. Without one nothing speaks of a bank or a sync.
    public var hasFeed: Bool
    public var names: PathNames
    public var values: Values
    public var today: LedgerDay?

    public init(
        accountPath: String, currency: String, hasFeed: Bool, names: PathNames, values: Values,
        today: LedgerDay?
    ) {
        self.accountPath = accountPath
        self.currency = currency
        self.hasFeed = hasFeed
        self.names = names
        self.values = values
        self.today = today
    }

    public func day(_ day: LedgerDay?) -> String {
        values.day(day, today.map { .inYear(of: $0) } ?? .medium)
    }
}
