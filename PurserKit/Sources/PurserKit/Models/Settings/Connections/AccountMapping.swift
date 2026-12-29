import Foundation

/// The Map sheet: which Purser account a bank account feeds. It starts from what the server
/// proposes, or from the bank's name where there is no proposal.
public struct AccountMapping: Hashable, Sendable {
    /// An account of the household that the bank account can feed.
    public struct Existing: Hashable, Sendable, Identifiable {
        public let id: String
        public let name: String
        public let type: String
        let isFed: Bool
        /// The day after its last posted transaction, where it has any.
        public let proposedStart: LedgerDay?
        /// Its own start date.
        public let start: LedgerDay?

        /// Its name, and what choosing it does.
        public func words(_ values: Values) -> String {
            var words = name
            if isFed { words += " (replaces its current feed)" }
            if let proposedStart { words += " · imports from \(values.day(proposedStart))" }
            return words
        }
    }

    public let externalID: String
    public let bankName: String
    public let currency: String
    public let existing: [Existing]
    private let proposal: JSONValue?

    /// It becomes a new account, and not `account`.
    public var isNew = true {
        didSet { if isNew != oldValue { startsFromBalance = isNew } }
    }
    public var name: String { didSet { if name != oldValue { derivePath() } } }
    public var type: String { didSet { if type != oldValue { derivePath() } } }
    public private(set) var path: String
    private var isPathTyped = false

    /// The existing account it feeds.
    public var account: String? {
        didSet { if account != oldValue { importsFrom = chosen?.proposedStart } }
    }
    /// The first day whose transactions come in, for an account that has some.
    public var importsFrom: LedgerDay?
    /// The person's choice. `canStartFromBalance` says whether it counts.
    public var startsFromBalance: Bool

    /// Nil without what only an administrator sees of the bank account.
    init?(_ feed: FeedAccount, accounts: [JSONValue]) {
        guard let details = feed.details, let external = details.text("external_id") else {
            return nil
        }
        self.init(details, external: external, accounts: accounts)
    }

    init(_ details: JSONValue, external: String, accounts: [JSONValue] = []) {
        externalID = external
        bankName = details.text("name") ?? external
        currency = details.text("currency") ?? "USD"
        existing = Self.existing(accounts, currency: currency)
        if case .object? = details["proposal"] {
            proposal = details["proposal"]
        } else {
            proposal = nil
        }
        let type = proposal?.text("type") ?? Self.guessType(bankName)
        self.type = type
        name = proposal?.text("name") ?? bankName
        path =
            proposal?.text("path") ?? Self.path(type: type, name: bankName, external: external)
        startsFromBalance = proposal?["starting_balance"] != .bool(false)
    }

    public static let types = [
        "checking", "savings", "credit_card", "cash", "brokerage", "loan", "property",
    ]

    /// The open accounts in the bank account's currency.
    static func existing(_ accounts: [JSONValue], currency: String) -> [Existing] {
        accounts.compactMap { account in
            guard let id = account.text("id"), account.text("closed_at") == nil,
                !account.flag("is_virtual"), account.text("currency") == currency
            else { return nil }
            return Existing(
                id: id, name: account.text("name") ?? "", type: account.text("type") ?? "",
                isFed: account.text("external_id") != nil,
                proposedStart: account.day("proposed_feed_start"),
                start: account.day("feed_start"))
        }
    }

    public var chosen: Existing? { existing.first { $0.id == account } }

    // MARK: The path

    public mutating func type(path: String) {
        guard path != self.path else { return }
        self.path = path
        isPathTyped = true
    }

    private mutating func derivePath() {
        guard !isPathTyped else { return }
        path = Self.path(type: type, name: name, external: externalID)
    }

    /// Cards and loans go under liabilities, everything else under assets.
    static func path(type: String, name: String, external: String) -> String {
        let isOwed = type == "credit_card" || type == "loan"
        return "\(isOwed ? "liabilities" : "assets").\(label(name.isEmpty ? external : name))"
    }

    private static func label(_ name: String) -> String {
        var label = ""
        for character in name.lowercased() {
            if character == "_" || character.isASCII && (character.isLetter || character.isNumber) {
                label.append(character)
            } else if label.last != "_" {
                label.append("_")
            }
        }
        return label.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    }

    // MARK: The type

    /// The type a bank account's name suggests. What a bank calls the product wins over a brand:
    /// "Discover Online Savings" is savings. Anything else is checking, the commonest.
    static func guessType(_ name: String) -> String {
        let words = name.lowercased().replacing("401(k)", with: "401k")
            .split { !($0 == "_" || $0.isASCII && ($0.isLetter || $0.isNumber)) }
        let spaced = " \(words.joined(separator: " ")) "
        func has(_ phrases: String...) -> Bool { phrases.contains { spaced.contains(" \($0) ") } }
        func starts(_ stems: String...) -> Bool {
            words.contains { word in stems.contains { word.hasPrefix($0) } }
        }
        if has("checking", "chequing") { return "checking" }
        if has("saving", "savings", "money market") { return "savings" }
        if has("mortgage", "loan", "heloc", "line of credit") { return "loan" }
        if starts(
            "brokerage", "investment", "investing", "ira", "roth", "401k", "403b", "retirement",
            "securities")
        {
            return "brokerage"
        }
        if has("credit", "card", "visa", "mastercard", "amex", "american express") {
            return "credit_card"
        }
        return "checking"
    }

    /// Why this type is proposed. It holds only while the type is the proposed one.
    public var typeNote: String? {
        guard isNew, let proposal else { return nil }
        if proposal.text("note") != nil {
            return "The bank also lists investments in this account. If it is an investment "
                + "account, choose Brokerage."
        }
        guard type == proposal.text("type") else { return nil }
        return switch proposal.text("type_basis") {
        case "holdings": "Proposed because the bank lists holdings for this account."
        case "name": "Proposed from the bank's name for this account."
        case "balance":
            "Proposed because the account owes money; the bank's name does not say what it is."
        case "default":
            "The bank's data does not say what kind of account this is. Please check the type."
        default: nil
        }
    }

    public static let typeHelp =
        "After mapping, the type can change only among checking, savings and cash."

    /// Another bank login already brings what looks like the same account.
    public var duplicateNote: String? {
        guard proposal?.text("action") == "ignore" else { return nil }
        // An ID of the server's own says nothing to a person.
        let other = proposal?.text("duplicate_of").flatMap { $0.hasPrefix("fa_") ? nil : $0 }
        return "This looks like an account another bank login already delivers"
            + (other.map { " (\($0))" } ?? "")
            + ". If it is the same account, ignore it instead of mapping it."
    }

    // MARK: The balance and the first day

    /// Only a balance that is the sum of its transactions can start from the bank's.
    public var canStartFromBalance: Bool {
        ["checking", "savings", "credit_card", "cash"]
            .contains(isNew ? type : chosen?.type ?? "")
    }

    public static let balanceHelp =
        "The bank sends about three months of transactions and no balance from before them. Purser "
        + "adds one starting entry so the account matches the balance the bank reports, and lowers "
        + "that entry by itself if you import older history later."

    /// What the first day means for the chosen account. Nil where it has no transactions.
    public func startHelp(_ values: Values) -> String? {
        guard !isNew, let chosen else { return nil }
        if let proposed = chosen.proposedStart {
            return "Proposed: \(values.day(proposed)), the day after this account's last posted "
                + "transaction. A new connection can name the bank account differently, so an "
                + "earlier day can bring the same transactions in twice."
        }
        return chosen.start.map {
            "Transactions import from \(values.day($0)), this account's own start date."
        }
    }

    public static let importHelp =
        "Transactions already fetched for this bank account import as soon as it is mapped."

    // MARK: Saving

    public var isReady: Bool { isNew ? !path.cleaned.isEmpty : chosen != nil }

    var body: JSONValue {
        var body: [String: JSONValue] = [
            "external_id": .string(externalID),
            "starting_balance": .bool(canStartFromBalance && startsFromBalance),
        ]
        if isNew {
            let name = name.cleaned
            body["create"] = [
                "name": .string(name.isEmpty ? bankName : name), "type": .string(type),
                "path": .string(path.cleaned), "currency": .string(currency),
            ]
        } else {
            body["account_id"] = .string(account ?? "")
            if chosen?.proposedStart != nil, let importsFrom {
                body["feed_start"] = .string(importsFrom.iso)
            }
        }
        return .object(body)
    }
}

extension String {
    var cleaned: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
