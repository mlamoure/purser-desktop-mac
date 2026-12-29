import Foundation

/// A bank account as a provider delivers it. What every session may know comes from
/// `/connections/inventory`; its balance and what feeds it in Purser from the administrator's
/// `/connections/{id}/discovered`.
public struct FeedAccount: Hashable, Sendable {
    let known: JSONValue?
    let details: JSONValue?

    init(known: JSONValue? = nil, details: JSONValue? = nil) {
        self.known = known
        self.details = details
    }

    /// The balances and what it maps to are known: the session is an administrator's.
    public var hasDetails: Bool { details != nil }

    /// The provider's own ID, which mapping and ignoring name.
    public var externalID: String? { details?.text("external_id") ?? known?.text("external_id") }

    /// Its name at the bank.
    public var name: String {
        details?.text("name") ?? known?.text("name") ?? details?.text("external_id")
            ?? "Unnamed account"
    }

    /// The last characters of its number, where the provider gives them apart from the name.
    public var mask: String? { details?.text("mask") }

    /// The path of the Purser account it feeds.
    public var path: String? { details?.text("mapped_account_path") ?? known?.text("account") }
    public var mappedID: String? { details?.text("mapped_account_id") }
    var mappedName: String? { details?.text("mapped_account_name") }

    public var isIgnored: Bool { (details ?? known)?.flag("ignored") ?? false }

    /// Neither in Purser nor ignored: it waits for the person.
    public var isWaiting: Bool {
        if let details { return details.text("mapped_account_id") == nil && !isIgnored }
        return known.map { $0.text("account") == nil && !isIgnored } ?? false
    }

    /// Its balance has not changed at the bank for longer than the person allows.
    public var isStale: Bool { known.map { $0.flag("stale") && $0.flag("connected") } ?? false }
    /// The Purser account it fed is closed.
    public var isClosed: Bool { known?.flag("closed") ?? false }
    public var isAmbiguous: Bool {
        known?.flag("ambiguous") == true || details?.flag("ambiguous") == true
    }
    var isConnected: Bool { known?.flag("connected") ?? false }

    public var issue: FeedIssue? { FeedIssue(known?["issue"]) }

    public var currency: String { details?.text("currency") ?? "USD" }
    public var balance: Money? { details?.money("balance") }
    public var balanceDate: LedgerDay? {
        known?.day("balance_date") ?? details?.day("balance_date")
    }
    public var daysSinceBalance: Int { known?.number("days_since_balance") ?? 0 }

    /// Purser's balance to compare with. Nil for an account that is not compared.
    public var ledgerBalance: Money? { details?.money("ledger_balance") }
    /// The bank's balance less Purser's. Nil when they agree.
    public var difference: Money? { details?.money("drift") }
    public var basis: BalanceBasis? { details?.text("drift_basis").flatMap(BalanceBasis.init) }
    var learnedBasis: BalanceBasis? {
        details?.text("drift_basis_learned").flatMap(BalanceBasis.init)
    }
    public var isPinned: Bool { details?.flag("drift_basis_pinned") ?? false }

    var cashDifference: Money? { known?.money("cash_difference") }
    var isUnvested: Bool { known?.flag("unvested") ?? false }
}

/// What went wrong at a bank or for one of its accounts, in the provider's words.
public struct FeedIssue: Hashable, Sendable {
    public let code: String
    public let message: String

    init?(_ issue: JSONValue?) {
        guard let issue, issue["code"] != nil || issue["message"] != nil else { return nil }
        code = issue.text("code") ?? ""
        message = issue.text("message") ?? ""
    }
}

/// Which balance of Purser's a bank's is compared with.
public enum BalanceBasis: String, Hashable, Sendable, CaseIterable {
    case pendingInclusive = "pending_inclusive"
    case postedOnly = "posted_only"

    public var name: String { self == .pendingInclusive ? "incl. pending" : "posted only" }

    /// What it means, for the difference's help tag.
    public var help: String {
        switch self {
        case .pendingInclusive:
            "Measured against the ledger balance including pending transactions."
        case .postedOnly:
            "This bank leaves pending charges out of its balance, so drift is measured against "
                + "posted transactions only."
        }
    }
}

/// One sign-in at a bank, with its accounts.
public struct BankLogin: Hashable, Sendable {
    public let key: String
    public let name: String
    /// "login 2", where several logins have the bank's name.
    public internal(set) var label: String?
    public internal(set) var issue: FeedIssue?
    /// What the person does about the issue: `simplefin_bridge`, `repair` or `link_again`.
    public internal(set) var action: String?
    /// The accounts of a Plaid link that this release does not read.
    public internal(set) var otherAccounts = 0
    public internal(set) var accounts: [FeedAccount] = []

    init(key: String, name: String?) {
        self.key = key
        self.name = name ?? "Unknown bank"
    }

    public var title: String { [name, label].compactMap(\.self).joined(separator: " · ") }

    /// The person has to sign in at the bank again, or repair a Plaid link.
    public var needsLogin: Bool {
        needsRepair || action == "link_again" || issue?.code.hasPrefix("con.auth") == true
    }

    public var needsRepair: Bool { action == "repair" }

    /// How it stands, in a word.
    public var state: FeedState {
        if needsLogin { return FeedState("needs login", .bad) }
        return issue == nil ? FeedState("ok", .good) : FeedState("error", .warning)
    }

    /// What the person does about it, its error, or how many accounts it has.
    public func words(_ values: Values) -> String {
        switch action {
        case "repair":
            return "Repair this Plaid link; its accounts stop updating until you do."
        case "link_again":
            return "Plaid no longer has this link. Link it again through Plaid to resume updates."
        default: break
        }
        if needsLogin {
            return "Log in to this bank again in SimpleFIN Bridge; its accounts stop updating "
                + "until you do."
        }
        return issue?.message ?? values.count(accounts.count, "account", "accounts")
    }

    /// What this release leaves out of a Plaid link.
    public func leftOut(_ values: Values) -> String? {
        guard otherAccounts > 0 else { return nil }
        let count = values.count(otherAccounts, "bank or card account", "bank or card accounts")
        return "\(count) at this link \(otherAccounts == 1 ? "is" : "are") not read: this version "
            + "reads only investment accounts."
    }
}

/// How something stands, and how good that is.
public struct FeedState: Hashable, Sendable {
    public enum Tone: Hashable, Sendable { case good, warning, bad, quiet }
    public let words: String
    public let tone: Tone

    public init(_ words: String, _ tone: Tone) {
        self.words = words
        self.tone = tone
    }
}

extension BankLogin {
    /// A connection's banks from the inventory, joined with what an administrator sees of each
    /// account. The banks that need the person come first, then those with an account that waits;
    /// in a bank the waiting accounts lead and the ignored ones end the list.
    static func list(inventory: JSONValue?, discovered: [JSONValue] = []) -> [BankLogin] {
        var logins: [BankLogin] = []
        // Where each ID is first. An ID that two logins share stays two accounts.
        var places: [String: (login: Int, account: Int)] = [:]
        for (index, entry) in (inventory?.list("logins") ?? []).enumerated() {
            var login = BankLogin(
                key: entry.text("conn_id") ?? "login-\(index)", name: entry.text("institution"))
            login.issue = FeedIssue(entry["issue"])
            login.action = entry.text("action")
            login.otherAccounts = entry.number("other_accounts") ?? 0
            for account in entry.list("accounts") {
                if let id = account.text("external_id"), places[id] == nil {
                    places[id] = (logins.count, login.accounts.count)
                }
                login.accounts.append(FeedAccount(known: account))
            }
            logins.append(login)
        }
        for details in discovered {
            if let place = details.text("external_id").flatMap({ places[$0] }) {
                let account = logins[place.login].accounts[place.account]
                if account.details == nil {
                    logins[place.login].accounts[place.account] = FeedAccount(
                        known: account.known, details: details)
                    continue
                }
            }
            let key = details.text("conn_id") ?? "bank-\(details.text("org") ?? "")"
            let place =
                logins.firstIndex { $0.key == key }
                ?? {
                    logins.append(BankLogin(key: key, name: details.text("org")))
                    return logins.count - 1
                }()
            logins[place].accounts.append(FeedAccount(details: details))
        }
        number(&logins)
        for index in logins.indices {
            logins[index].accounts = sorted(logins[index].accounts) {
                $0.isWaiting ? 0 : $0.isIgnored ? 2 : 1
            }
        }
        return sorted(logins) {
            $0.issue != nil ? 0 : $0.accounts.contains(where: \.isWaiting) ? 1 : 2
        }
    }

    private static func number(_ logins: inout [BankLogin]) {
        let uses = Dictionary(grouping: logins, by: \.name).mapValues(\.count)
        var seen: [String: Int] = [:]
        for index in logins.indices {
            let name = logins[index].name
            seen[name, default: 0] += 1
            if uses[name, default: 0] > 1 { logins[index].label = "login \(seen[name]!)" }
        }
    }

    /// By rank, and as they were within one.
    private static func sorted<T>(_ list: [T], rank: (T) -> Int) -> [T] {
        list.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }
}

extension JSONValue {
    func moment(_ key: String) -> Date? { text(key).flatMap { try? Timestamps().decode($0) } }

    /// The strings of a list.
    func texts(_ key: String) -> [String] { list(key).compactMap(\.stringValue) }
}
