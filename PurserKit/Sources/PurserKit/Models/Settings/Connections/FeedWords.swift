import Foundation

/// What the Connections pane says of a fetch that ended, and the help beside its controls.
public enum FeedWords {
    /// Fetch Older History.
    static func olderHistory(_ result: JSONValue, _ values: Values) -> String {
        var words =
            "Fetched "
            + values.count(result.number("windows_fetched") ?? 0, "window", "windows")
        if let day = result.day("coverage_start") { words += " back to \(values.day(day))" }
        words += " — \(result.number("imported") ?? 0) imported. "
        words +=
            result.flag("backfill_complete")
            ? "All available history fetched." : "Run again to continue."
        if case .object(let overlap)? = result["qif_overlap"], !overlap.isEmpty {
            let names = PathNames([(path: String, name: String)]())
            let parts = overlap.keys.sorted().map { path in
                "\(names.name(path)) (\(result["qif_overlap"]?.number(path) ?? 0))"
            }
            words +=
                " Manual QIF rows overlap this backfilled range and may be duplicates: "
                + "\(parts.joined(separator: ", "))."
        }
        return words
    }

    /// Re-fetch a Date Range.
    static func range(_ result: JSONValue, _ values: Values) -> String {
        let accounts = values.count(result.list("accounts").count, "account", "accounts")
        return "\(values.day(result.day("start"))) to \(values.day(result.day("end"))): "
            + "\(result.number("imported") ?? 0) imported, \(result.number("skipped") ?? 0) "
            + "already in the ledger (\(accounts))."
    }

    public static let olderHelp =
        "A new connection starts with about 90 days. Fetching further back may take several runs: "
        + "the Bridge allows about 24 fetches a day, and how far back a bank goes varies."
    public static let rangeHelp =
        "Fetches the range again and imports only what the ledger is missing. Use it for a gap a "
        + "bank outage left. At most 90 days per run, and the bank serves about 90 days of "
        + "history; each run uses some of the day's 24 fetches."
    public static let addHelp =
        "Create a setup token in SimpleFIN Bridge and paste it here. It works once; Purser trades "
        + "it for an access link that is stored encrypted."
    public static let comparisonHelp =
        "Some banks leave pending charges out of the balance they report. Purser learns which from "
        + "each account's sync history and compares on that basis; pin it when the history is "
        + "short or misleading."
    public static let comparedHelp =
        "“Compared with Purser” checks the bank's balance against the Purser account's; a "
        + "difference is a warning, never a block. Loans and property move to the balance the bank "
        + "reports, and investment accounts are checked through their holdings."

    /// How far back the bank was asked.
    public static func history(_ connection: FeedConnection, _ values: Values) -> String {
        if connection.hasAllHistory { return "All history fetched" }
        let day = connection.fetchedBackTo.map { values.day($0) } ?? "about 90 days ago"
        return "Fetched back to \(day)"
    }

    // MARK: Removing

    /// What Remove Connection does, with the accounts that become manual.
    public static func removal(_ accounts: [String]) -> String {
        "It stops syncing for good. Purser forgets the access; revoke it at SimpleFIN Bridge if "
            + "you want it stopped there too.\n\n"
            + (accounts.isEmpty
                ? "No Purser account takes its feed."
                : "These accounts keep every transaction and become manual until you map them to "
                    + "another connection: \(accounts.joined(separator: ", ")).")
    }

    static func removed(_ accounts: [String]) -> String {
        (accounts.isEmpty
            ? "No Purser account took its feed."
            : "These accounts keep their history and are manual until you map them again: "
                + "\(accounts.joined(separator: ", ")).")
            + " To stop the access at SimpleFIN Bridge too, revoke it there."
    }
}

/// How one account's balance is compared: learned from its syncs, or pinned.
public struct BasisChoice: Hashable, Sendable, Identifiable {
    /// Nil lets the sync history decide.
    public let basis: BalanceBasis?
    public let title: String
    public var id: String { basis?.rawValue ?? "auto" }

    public static func all(_ account: FeedAccount) -> [BasisChoice] {
        let learned = (account.learnedBasis ?? account.basis).map { " (learned: \($0.name))" }
        return [BasisChoice(basis: nil, title: "Auto\(learned ?? "")")]
            + BalanceBasis.allCases.map { BasisChoice(basis: $0, title: "Pin \($0.name)") }
    }
}
