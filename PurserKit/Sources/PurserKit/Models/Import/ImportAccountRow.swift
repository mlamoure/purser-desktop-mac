import Foundation
import PurserAPI

/// The groups of the Accounts step, in their order.
public enum ImportAccountGroup: Int, CaseIterable, Sendable {
    case needsYou, created, matched, leftOut

    public var title: String {
        switch self {
        case .needsYou: "Needs you"
        case .created: "Will be created"
        case .matched: "Matches an account you have"
        case .leftOut: "Left out"
        }
    }
}

extension ImportAccount {
    /// Why the person has to look at it, which the starting request could not settle. The account
    /// stays under "Needs you" after the choice, so that the choice can be seen.
    /// `latest` is the account in the newest count for the target it has now, which knows where a
    /// bank feed starts.
    func need(
        _ start: ImportRequest, latest: ImportAccount? = nil,
        currency: String = Values.unknownCurrency, _ values: Values
    ) -> String? {
        let suggested = start.target(of: name)
        if let existing, existing.review != nil {
            if existing.closed {
                return "A Purser account named alike, \(existing.path), is closed and takes no new "
                    + "rows. Reopen it to import into it, create another account, or leave this "
                    + "one out."
            }
            return "A Purser account named alike, \(existing.path), is open; this one is "
                + "\(isClosed ? "closed" : "open"). Same account?"
        }
        if hasUnknownType, transactions > 0, existing == nil {
            return "Quicken's type “\(quickenType ?? "")” has no Purser match. Choose a type, or "
                + "leave it out."
        }
        if isUnnamed { return "The file names no account. Choose where its rows go." }
        if transactions > 0, !isInvestment {
            if suggested == .leaveOut {
                return "Left out for now: another account of the file takes its suggested path. "
                    + "Choose where it goes."
            }
            if suggested == nil, !transfersOnly {
                return "No account path can be made from its name. Choose an account, or leave it "
                    + "out."
            }
        }
        if let check = latest?.cutoffCheck, check.differs {
            return Self.words(for: check, currency: currency, values)
        }
        return nil
    }

    /// The currency of what it holds: of the account its rows go to, or as the file has it. The
    /// server makes a new account in dollars when the file names no currency. Nil when nothing of
    /// it is imported.
    func currency(_ target: ImportTarget?, known: [ImportPurserAccount]) -> String? {
        switch target {
        case .account(let key):
            known.first { $0.path == key || $0.id == key }?.currency ?? Values.unknownCurrency
        case .create: currency ?? "USD"
        case .leaveOut, nil: nil
        }
    }

    static func words(
        for check: ImportCutoffCheck, currency: String, _ values: Values
    ) -> String {
        let start = "Your bank feed starts \(values.day(check.firstFeedDate))."
        guard check.differs else { return start }
        let file = values.money(check.fileBalance, currency: currency)
        let ledger = values.money(check.ledgerBalance, currency: currency)
        return start + " With that cutoff, the file and Purser differ that day: \(file) in the "
            + "file and \(ledger) in Purser."
    }

    /// The commit would refuse it: it has rows of its own, and nobody has said where they go.
    func isUnresolved(_ request: ImportRequest) -> Bool {
        request.target(of: name) == nil && transactions > 0 && !isInvestment && !transfersOnly
    }

    func group(_ request: ImportRequest, needsYou: Bool) -> ImportAccountGroup {
        if needsYou { return .needsYou }
        return switch request.target(of: name) {
        case nil, .leaveOut: .leftOut
        case .create: .created
        case .account: .matched
        }
    }

    public var label: String { isUnnamed ? "The file's rows" : name }

    /// A new account can have the file's own name: the server makes a path from it, and no other
    /// account has that path.
    var canCreateAsNamed: Bool {
        !isUnnamed && !hasUnknownType && suggestedPath != nil && existing?.match != "path"
    }

    var fileType: String { suggestedType ?? type }

    /// Its type, and when it was closed.
    func kindWords(_ values: Values) -> String {
        var words =
            transfersOnly
            ? "Named only in transfers" : quickenType ?? values.choice(.accountType, type)
        if isClosed { words += " · closed \(closedOn?.prefix(4) ?? "")" }
        return words
    }

    /// `2014 to Dec 2026`; to the year alone when it is closed.
    func span(_ values: Values) -> String {
        guard let firstDate else { return Values.missing }
        let last = lastDate ?? ""
        let end =
            isClosed
            ? String(last.prefix(4)) : LedgerDay(last).map { values.month($0, short: true) } ?? last
        return "\(firstDate.prefix(4)) to \(end)"
    }

    var leftOutWords: String {
        if transfersOnly { return "Its transfers import as one-sided rows" }
        if transactions == 0 { return "No transactions in the file" }
        return "Its rows are not imported; transfers into it import one-sided"
    }
}

/// One thing the pop-up of an account offers.
public enum ImportTargetChoice: Hashable, Sendable {
    /// Nothing is chosen yet.
    case undecided
    /// A new account with the file's name, of a type.
    case create(type: String)
    /// A new account the person names.
    case createNamed
    case account(path: String)
    case leaveOut
}

/// An account's row in the Accounts step.
public struct ImportAccountRow: Identifiable, Hashable, Sendable {
    public struct Choice: Hashable, Sendable {
        public let choice: ImportTargetChoice
        public let title: String
    }

    public let account: ImportAccount
    public let group: ImportAccountGroup
    /// Why it needs the person, whole.
    public let need: String?
    public let kind: String
    public let span: String
    public let rows: String
    /// What the choice comes to, for the line under the pop-up.
    public let outcome: String
    public let chosen: ImportTargetChoice
    /// What the pop-up lists before the accounts Purser has.
    public let creates: [Choice]
    public let accounts: [Choice]
    /// The name and type of a new account the person names, while `chosen` is `.createNamed`.
    public let newName: String
    public let newType: String
    /// The days the import may stop at, where a bank feed goes on.
    public let cutoffs: [CutoffChoice]
    public let cutoff: LedgerDay?
    public let cutoffWords: String?
    /// A cutoff without a check of the server's: a day the person may change.
    public let hasFreeCutoff: Bool
    /// The question whether the amounts are reversed, and its answer.
    public let flip: Flip?

    public struct CutoffChoice: Hashable, Sendable {
        public let day: LedgerDay
        public let title: String
    }

    public struct Flip: Hashable, Sendable {
        public let title: String
        public let isOn: Bool
    }

    public var id: String { account.name }
    /// Longer than there is room for in a row.
    public var hasLongOutcome: Bool { outcome.count > 36 }
    /// Something about it can be set beyond where it goes.
    public var hasDetails: Bool {
        chosen == .createNamed || !cutoffs.isEmpty || hasFreeCutoff || flip != nil
    }
}

/// What the person is naming, before it is a target the server can take.
struct ImportNaming: Hashable, Sendable {
    var name: String
    var type: String
}

extension ImportAccountRow {
    init(
        _ account: ImportAccount, latest: ImportAccount?, request: ImportRequest,
        start: ImportRequest, naming: ImportNaming?, made: String? = nil,
        known: [ImportPurserAccount],
        isQuicken: Bool, values: Values
    ) {
        self.account = account
        let target = request.target(of: account.name)
        let currency = account.currency(target, known: known) ?? Values.unknownCurrency
        let need = account.need(start, latest: latest, currency: currency, values)
        self.need = need
        group = account.group(request, needsYou: need != nil)
        kind = account.kindWords(values)
        span = account.span(values)
        rows = values.number(account.transactions)
        let chosen = Self.chosen(target, account, isNaming: naming != nil)
        self.chosen = chosen
        creates = Self.creates(account, values)
        // A closed account takes no new rows. It is listed where it is the target already: the
        // file was imported before, and nothing more goes to it.
        accounts = known.filter { !$0.isVirtual }.compactMap { known in
            let isTarget = target == .account(known.path) || target == .account(known.id)
            guard !known.isClosed || isTarget else { return nil }
            return Choice(
                choice: .account(path: known.path),
                title: known.name + (known.isClosed ? " (closed)" : ""))
        }
        if let naming {
            (newName, newType) = (naming.name, naming.type)
        } else if case .create(let name, let type, _) = target {
            (newName, newType) = (name ?? "", type ?? account.fileType)
        } else {
            (newName, newType) = ("", account.fileType)
        }
        outcome = Self.outcome(target, account, latest: latest, made: made, known: known)

        let isImported = target != nil && target != .leaveOut
        let check = latest?.cutoffCheck
        cutoff = request.cutoff(of: account.name)
        if let check, case .account = target {
            cutoffWords = ImportAccount.words(for: check, currency: currency, values)
            cutoffs = check.choices.map { Self.cutoff($0, values) }
            hasFreeCutoff = false
        } else {
            cutoffWords = nil
            cutoffs = []
            hasFreeCutoff = isImported && cutoff != nil
        }
        // As the newest count has it: the first look at a file does not know the account that the
        // person picks, and whether signs are reversed depends on its type. For an account still
        // to be created the server says it only by suggesting the flip.
        let type = Self.type(of: target, account, known)
        let isAsked = latest?.sign.suspect == true || request.asksAboutSigns(of: account.name)
        flip =
            isImported && !isQuicken && isAsked
            ? Flip(
                title: "Amounts look reversed for a "
                    + "\(values.choice(.accountType, type).lowercased()): flip their signs",
                isOn: request.flipsSigns(of: account.name)) : nil
    }

    private static func type(
        of target: ImportTarget?, _ account: ImportAccount, _ known: [ImportPurserAccount]
    ) -> String {
        switch target {
        case .account(let path):
            known.first { $0.path == path || $0.id == path }?.type ?? account.type
        case .create(_, let type, _): type ?? account.type
        case .leaveOut, nil: account.type
        }
    }

    private static func chosen(
        _ target: ImportTarget?, _ account: ImportAccount, isNaming: Bool
    ) -> ImportTargetChoice {
        if isNaming { return .createNamed }
        switch target {
        case nil: return .undecided
        case .leaveOut: return .leaveOut
        case .account(let path): return .account(path: path)
        case .create(let name, let type, let path):
            // A name the person typed shows as that name, whatever the type.
            guard name ?? account.name == account.name, !account.isUnnamed else {
                return .createNamed
            }
            if account.hasUnknownType {
                return path == nil ? .create(type: type ?? account.type) : .createNamed
            }
            return account.canCreateAsNamed ? .create(type: account.fileType) : .createNamed
        }
    }

    private static func creates(_ account: ImportAccount, _ values: Values) -> [Choice] {
        var types: [String] = []
        if account.hasUnknownType, !account.isUnnamed, account.existing == nil {
            types = ImportWords.accountTypes
        } else if account.canCreateAsNamed {
            types = [account.fileType]
        }
        return types.map { type in
            Choice(
                choice: .create(type: type),
                title: "Create New: \(account.name) (\(values.choice(.accountType, type)))")
        } + [Choice(choice: .createNamed, title: "Create New Account with a Name…")]
    }

    private static func outcome(
        _ target: ImportTarget?, _ account: ImportAccount, latest: ImportAccount?,
        made: String?, known: [ImportPurserAccount]
    ) -> String {
        func isThere(_ path: String) -> String {
            "Goes into \(path), which an earlier import made: nothing new is created"
        }
        switch target {
        case nil: return ""
        case .leaveOut: return account.leftOutWords
        case .create(_, _, let path):
            if let found = latest?.foundCreated {
                return isThere(found)
            }
            let place =
                latest?.willCreate?.path ?? path
                ?? (account.canCreateAsNamed ? account.suggestedPath : nil)
            return place.map { "New at \($0)" } ?? "New"
        case .account(let path):
            if path == made { return isThere(path) }
            guard let found = known.first(where: { $0.path == path || $0.id == path }) else {
                return ""
            }
            let how = account.existing?.path == found.path ? "Same name" : "Chosen"
            return how + (found.hasFeed ? " · Bank feed" : "")
        }
    }

    private static func cutoff(
        _ choice: ImportCutoffCheck.Choice, _ values: Values
    ) -> CutoffChoice {
        var words = choice.suggested ? "suggested; " : ""
        words +=
            choice.leftOut.rows > 0
            ? "\(values.count(choice.leftOut.rows, "row")) booked by neither" : "nothing left out"
        if choice.overlap.rows > 0 {
            let rows = values.count(choice.overlap.rows, "row")
            words += "; \(rows) \(choice.overlap.rows == 1 ? "overlaps" : "overlap") the feed"
        }
        return CutoffChoice(
            day: choice.cutoff, title: "Until \(values.day(choice.cutoff)) (\(words))")
    }
}

/// An account Purser has, as far as an import needs it.
public struct ImportPurserAccount: Hashable, Sendable, Identifiable {
    public let id: String
    public let path: String
    public let name: String
    public let type: String
    public let isClosed: Bool
    public let isVirtual: Bool
    public let hasFeed: Bool
    public let currency: String
}

extension ImportPurserAccount {
    init(_ account: Components.Schemas.AccountOut) {
        self.init(
            id: account.id, path: account.path, name: account.name, type: account._type,
            isClosed: account.closedAt != nil, isVirtual: account.isVirtual,
            hasFeed: account.feedProvider != nil, currency: account.currency)
    }
}
