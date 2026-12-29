/// The sign in a row's first column: whether the bank's balance has the row.
public struct ClearedMark: Hashable, Sendable {
    public enum State: String, Sendable {
        case cleared
        case pending
        case notCleared = "not_cleared"

        public var words: String {
            switch self {
            case .cleared: "cleared"
            case .pending: "pending at the bank"
            case .notCleared: "not cleared"
            }
        }
    }

    public let state: State
    /// The mark is a person's, so a person may take it away.
    public let isPersonal: Bool
    /// `Cleared: the bank posted it on Dec 11`
    public let words: String

    /// Nil for a row without a mark: a plan, or an account whose rows have none.
    init?(_ row: RegisterTransaction, in context: RegisterContext) {
        guard let state = row.clearingStatus.flatMap(State.init), let date = row.clearingDate
        else { return nil }
        self.state = state
        isPersonal = state == .cleared && row.clearingMarked
        let day = context.day(date)
        let unseen = context.hasFeed ? ", the online sync has not seen it yet" : ""
        words =
            switch state {
            case .cleared where isPersonal:
                // The mark ends no wait: such a row still wants its bank row.
                "Cleared: marked cleared on \(day)\(row.unmatched == nil ? "" : unseen)"
            case .cleared:
                context.hasFeed
                    ? "Cleared: the bank posted it on \(day)" : "Cleared: posted on \(day)"
            case .pending: "Pending at the bank since \(day): seen, not posted yet"
            case .notCleared: "Not cleared: in Purser since \(day)\(unseen)"
            }
    }

    /// What a click makes of it. Nil for the bank's own marks, which nobody changes here.
    public var toggled: Bool? {
        switch state {
        case .notCleared: true
        case .cleared: isPersonal ? false : nil
        case .pending: nil
        }
    }

    /// The words with what a click does.
    public var help: String {
        toggled.map { "\(words). \($0 ? "Mark it cleared" : "Mark it not cleared")" } ?? words
    }

    /// Marks a row's side in one account, or takes the mark away.
    public static func request(_ id: String, account: String, cleared: Bool) -> APIRequest {
        .json(
            "PUT", "/transactions/\(id)/cleared",
            ["cleared": .bool(cleared), "account": .string(account)])
    }
}
