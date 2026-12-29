import Foundation

/// Settings › General, in the web's words.
public enum GeneralWords {
    public static let timeZoneHelp =
        "The household's time zone decides what “today” is: when a bill is due or late, the week "
        + "of upcoming bills, net worth for today, and when a price or a bank feed is stale. "
        + "Purser also shows times (sign-ins, fetches, the audit log) in it. Scheduled jobs keep "
        + "running at their UTC times, and timestamps are stored in UTC."
    public static let matchingTitle =
        "When a bank transaction arrives for something Purser already recorded"
    public static let matchingHelp =
        "The other side of a transfer, a scheduled bill, a transaction you entered by hand, a "
        + "split entry. A match is certain when nothing else reads the bank transaction another "
        + "way: for a transfer, the exact opposite amount with a transfer word or a rule; for a scheduled "
        + "bill, the payee, the date and an amount the schedule's own Amount setting allows (the "
        + "exact amount for a fixed bill unless you change it, any amount for an estimate); for a "
        + "transaction you entered by hand, exactly its amount inside the days set below, when "
        + "the entry and the bank transaction are each other's only fit (its payee plays no part). "
        + "Anything else waits as a card. A scheduled bill matched at another amount than the scheduled "
        + "one is listed in Needs attention under Done for you, where you can send it back to "
        + "review. A bank transaction for a transfer you recorded yourself is added to it when it "
        + "is the only one of that amount within the transfer window; under Recommend it waits for your "
        + "approval too."
    public static let transferHelp =
        "Two bank transactions of exactly opposite amounts on two of your accounts are paired as a "
        + "transfer when they are at most this many days apart (5 by default): linked on their "
        + "own when certain, otherwise recommended. Those up to 7 days apart are recommended, not "
        + "linked on their own, unless a transfer rule you made covers them. In the register you "
        + "can link any two transactions yourself, whatever their dates."
    public static let entryLabel = "Match a manual transaction to a bank transaction within"
    public static let entryHelp =
        "A manual transaction matches the only bank transaction on its account with exactly its "
        + "amount inside this many days (0 to 14; 5 by default)."
    public static let attentionLabel = "Count uncategorized transactions from the last"
    public static let attentionHelp =
        "How many days back a transaction with no category counts toward the number of things "
        + "that need your attention, shown in the sidebar and on the Overview. Older ones stay "
        + "listed under Uncategorized transactions; only the count changes."
    public static let schedulesLabel = "Create scheduled transactions for the next"
    public static let schedulesHelp =
        "How far ahead Upcoming lists them. The forecast looks a year ahead whatever this says."
    public static let linksHelp =
        "Grafana base URL for dashboard deep links on tool responses. Leave blank to omit links."

    public static let transferWindows = 0...7

    /// `same day`, `up to 1 day apart`, `up to 5 days apart`.
    public static func transferWindow(_ days: Int) -> String {
        switch days {
        case 0: "same day"
        case 1: "up to 1 day apart"
        default: "up to \(days) days apart"
        }
    }
}

/// The time zones to choose from.
public enum TimeZoneChoices {
    /// This Mac's own, by its IANA name.
    public static var ofThisMac: String { TimeZone.autoupdatingCurrent.identifier }

    /// UTC first, then every zone this Mac knows, with the one in use even when it does not.
    public static func list(current: String) -> [String] {
        var names = TimeZone.knownTimeZoneIdentifiers.filter { $0.contains("/") }.sorted()
        if !current.isEmpty, current != "UTC", !names.contains(current) {
            names.insert(current, at: 0)
        }
        return ["UTC"] + names
    }

    /// The name on the list that was meant, whatever its case. Another name goes to the server as
    /// it is: it may know zones this Mac does not, and says so when it does not either.
    public static func meant(_ text: String, current: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return list(current: current).first { $0.caseInsensitiveCompare(text) == .orderedSame }
            ?? text
    }
}
