import Foundation

/// What the steps show and change. All of it follows from the file's preview, the newest count and
/// the choices.
extension ImportFlow {
    /// What went last from the server: the count, or while there is none the first look.
    var latest: ImportPreview? { counted?.preview ?? base }

    public var isAdministrator: Bool { session.person?.isAdministrator ?? false }
    public var values: Values { session.values }
    /// Nil until the server has said it.
    public var today: LedgerDay? { session.today }
    public var isQuicken: Bool { source?.kind == .quicken }

    // MARK: The header

    /// `18 KB`, or `CSV · 18 KB`, or for a Quicken file also what is in it.
    public var fileDetail: String {
        guard let source else { return "" }
        let size = ImportWords.size(source.size)
        guard source.kind == .quicken else {
            return "\(source.kind.rawValue.uppercased()) · \(size)"
        }
        guard let file = base?.file else { return "Quicken for Mac · \(size)" }
        return "Quicken for Mac · \(size) · \(values.count(file.accounts, "account")) · "
            + values.count(file.transactions, "register row")
    }

    /// What the server noticed while it read the file.
    public var notes: [ImportNote] { base?.warnings ?? [] }

    // MARK: What is left to decide

    var unresolvedAccounts: Int {
        base?.registerAccounts.count { $0.isUnresolved(request) } ?? 0
    }

    var unplacedCategories: Int { base?.categoryDetails.count { $0.isUnplaced(request) } ?? 0 }

    var missingSymbols: Int { latest?.symbolsNeeded(request).count ?? 0 }

    /// A member may not make an account whose holdings are entered by hand.
    var createsForbiddenAccounts: Bool {
        !isAdministrator && (base?.createsInvestments(request) ?? false)
    }

    /// How many decisions a step still has.
    public func left(in step: ImportStep) -> Int {
        switch step {
        case .accounts: unresolvedAccounts
        case .categories: unplacedCategories
        case .investments: missingSymbols + (createsForbiddenAccounts ? 1 : 0)
        case .file, .review: 0
        }
    }

    /// Why Continue waits, on the step that is shown.
    public var waitsFor: String? {
        switch step {
        case .accounts where unresolvedAccounts > 0:
            let count = unresolvedAccounts
            return count == 1
                ? "Choose where the account under Needs you goes to go on."
                : "Choose where the \(values.number(count)) accounts under Needs you go to go on."
        case .categories where unplacedCategories > 0:
            let count = unplacedCategories
            return count == 1
                ? "Place the category under Can't be placed to go on."
                : "Place the \(values.number(count)) categories under Can't be placed to go on."
        case .investments where createsForbiddenAccounts:
            return "Only an admin can create an account for holdings: leave it out, choose an "
                + "existing brokerage account, or ask an admin."
        case .investments where missingSymbols > 0:
            return missingSymbols == 1
                ? "Give the security without a ticker a symbol, or leave its account out, to go on."
                : "Give the \(values.number(missingSymbols)) securities without a ticker a symbol, "
                    + "or leave their accounts out, to go on."
        default: return nil
        }
    }

    /// The refusal of the choices as they are now.
    var openRefusal: Refusal? { refusal?.request == request ? refusal : nil }

    /// The server's sentence on them, on the step it belongs to.
    public var choiceRefusal: String? {
        openRefusal.flatMap { $0.step == step ? $0.sentence : nil }
    }

    /// What holds the import on Review.
    public var holds: [ImportHold] {
        var holds: [ImportHold] = []
        if unresolvedAccounts > 0 {
            let needs = unresolvedAccounts == 1 ? "needs" : "need"
            holds.append(
                ImportHold(
                    sentence: "\(values.count(unresolvedAccounts, "account")) of the file still "
                        + "\(needs) a target.", step: .accounts))
        }
        if unplacedCategories > 0 {
            holds.append(
                ImportHold(
                    sentence: "\(values.count(unplacedCategories, "category", "categories")) "
                        + "cannot be placed as named.", step: .categories))
        }
        if missingSymbols > 0 {
            let needs = missingSymbols == 1 ? "needs" : "need"
            holds.append(
                ImportHold(
                    sentence: "\(values.count(missingSymbols, "security", "securities")) without "
                        + "a ticker \(needs) a symbol.", step: .investments))
        }
        let isForbidden = !isStale && counted?.preview.investments?.requiresAdmin == true
        if createsForbiddenAccounts || (!isAdministrator && isForbidden) {
            holds.append(
                ImportHold(
                    sentence: "Only an admin can import investment accounts: leave them out, or "
                        + "ask an admin.", step: .investments))
        }
        return holds
    }

    // MARK: Accounts

    /// One group of the Accounts step. The count is of all its accounts, also those a filter hides.
    public struct AccountGroup: Identifiable {
        public let group: ImportAccountGroup
        public let count: Int
        public let rows: [ImportAccountRow]
        public var id: ImportAccountGroup { group }
    }

    public var accountGroups: [AccountGroup] {
        let typed = accountFilter.trimmingCharacters(in: .whitespaces)
        let all = Dictionary(grouping: accountRows, by: \.group)
        return ImportAccountGroup.allCases.compactMap { group in
            guard let rows = all[group], !showsOnlyNeeds || group == .needsYou else { return nil }
            let shown = rows.filter { row in
                (typed.isEmpty || row.account.label.localizedCaseInsensitiveContains(typed))
                    && (showsClosed || !row.account.isClosed)
            }
            return shown.isEmpty ? nil : AccountGroup(group: group, count: rows.count, rows: shown)
        }
    }

    var accountRows: [ImportAccountRow] {
        guard let base else { return [] }
        let latest = Dictionary(latest?.accounts.map { ($0.name, $0) } ?? []) { first, _ in first }
        let counted = counted?.request ?? start
        return base.registerAccounts.map { account in
            let target = request.target(of: account.name)
            // What was counted for another target says nothing about this one.
            let isCounted = target?.isLike(counted.target(of: account.name)) ?? false
            return ImportAccountRow(
                account, latest: isCounted ? latest[account.name] : nil, request: request,
                start: start,
                naming: naming[account.name], made: made[account.name], known: known,
                isQuicken: isQuicken, values: values)
        }
    }

    /// `4 accounts, 1 needs you, 2 will be created, 1 matches an account you have.`
    public var accountsSummary: String {
        let counts = Dictionary(grouping: accountRows, by: \.group).mapValues(\.count)
        var parts = [values.count(base?.registerAccounts.count ?? 0, "account")]
        func add(_ group: ImportAccountGroup, _ one: String, _ many: String) {
            guard let count = counts[group] else { return }
            parts.append("\(values.number(count)) \(count == 1 ? one : many)")
        }
        add(.needsYou, "needs you", "need you")
        add(.created, "will be created", "will be created")
        add(.matched, "matches an account you have", "match an account you have")
        add(.leftOut, "left out", "left out")
        let elsewhere =
            base?.accounts.contains(where: \.isInvestment) == true
            ? " Investment accounts are in the Investments step." : ""
        return parts.joined(separator: ", ") + "." + elsewhere
    }

    public var needsYouCount: Int { accountRows.count { $0.group == .needsYou } }

    /// How many accounts with rows Quicken marks closed.
    public var closedCount: Int {
        base?.registerAccounts.count { $0.isClosed && $0.transactions > 0 } ?? 0
    }

    public func choose(_ choice: ImportTargetChoice, for account: ImportAccount) {
        let name = account.name
        switch choice {
        case .undecided: return
        case .createNamed:
            guard !isLocked, naming[name] == nil else { return }
            naming[name] = ImportNaming(name: "", type: account.fileType)
            change { $0.send(name, to: nil) }
            return
        case .create(let type):
            let path = account.hasUnknownType ? nil : account.suggestedPath
            change { $0.send(name, to: .create(name: name, type: type, path: path)) }
        case .account(let path): change { $0.send(name, to: .account(path)) }
        case .leaveOut: change { $0.send(name, to: .leaveOut) }
        }
        if !isLocked { naming[name] = nil }
    }

    /// The name and type of the new account the person makes. Without a name it has no target.
    public func nameNew(_ account: ImportAccount, _ text: String, type: String) {
        guard !isLocked else { return }
        naming[account.name] = ImportNaming(name: text, type: type)
        let name = text.trimmingCharacters(in: .whitespaces)
        change {
            $0.send(
                account.name, to: name.isEmpty ? nil : .create(name: name, type: type, path: nil))
        }
    }

    public func setCutoff(_ day: LedgerDay?, of account: ImportAccount) {
        change { $0.setCutoff(day, of: account.name) }
    }

    public func setFlipsSigns(_ flips: Bool, of account: ImportAccount) {
        change { $0.setFlipsSigns(flips, of: account.name) }
    }

    // MARK: Categories

    public struct CategoryGroup: Identifiable {
        public let group: ImportCategoryGroup
        public let count: Int
        public let rows: [ImportCategoryRow]
        public var id: ImportCategoryGroup { group }
    }

    public var categoryGroups: [CategoryGroup] {
        let typed = categoryFilter.trimmingCharacters(in: .whitespaces)
        let all = Dictionary(grouping: categoryRows, by: \.group)
        return ImportCategoryGroup.allCases.compactMap { group in
            guard let rows = all[group], categoryGroup == nil || categoryGroup == group else {
                return nil
            }
            let shown = rows.filter { row in
                typed.isEmpty || row.category.name.localizedCaseInsensitiveContains(typed)
                    || (row.category.resolvesTo.first.map {
                        values.path($0.path, names).localizedCaseInsensitiveContains(typed)
                    } ?? false)
            }
            return shown.isEmpty ? nil : CategoryGroup(group: group, count: rows.count, rows: shown)
        }
    }

    var categoryRows: [ImportCategoryRow] {
        // A category's total is of every account of the file.
        let currency = currencies(of: base, request).shared()
        return (base?.categoryDetails ?? []).map {
            ImportCategoryRow(
                $0, request: request, known: knownCategories, names: names, currency: currency,
                values: values)
        }
    }

    /// The currencies of the file's accounts, by the names the file has for them.
    func currencies(of preview: ImportPreview?, _ request: ImportRequest) -> Currencies {
        var currencies = Currencies()
        for account in preview?.accounts ?? [] {
            if let currency = account.currency(request.target(of: account.name), known: known) {
                currencies.add(currency, for: [account.name])
            }
        }
        return currencies
    }

    public var categoriesSummary: String {
        let counts = Dictionary(grouping: categoryRows, by: \.group).mapValues(\.count)
        let all = base?.categoryDetails.count ?? 0
        let matched = counts[.matched] ?? 0
        var text =
            "\(values.count(all, "category", "categories")) in the file: "
            + "\(values.number(matched)) \(matched == 1 ? "goes" : "go") to a category you have, "
            + "\(values.number(counts[.created] ?? 0)) will be created"
        if let unplaced = counts[.unplaced] {
            text += ", \(values.number(unplaced)) can't be placed until you say where"
        }
        return text + ". You can rename new categories later in Settings › Categories."
    }

    public func place(_ category: ImportCategory, _ value: String) {
        change { $0.send(category: category.name, to: ImportCategoryRow.place(of: value)) }
    }

    // MARK: Investments

    public var investmentRows: [ImportInvestmentRow] {
        guard let base, let half = base.investments else { return [] }
        let plans = Dictionary(
            (latest?.investments?.accounts ?? []).map { ($0.fileAccount, $0.plan) }
        ) { first, _ in first }
        return base.investmentAccounts.map { account in
            ImportInvestmentRow(
                account, in: half, plan: plans[account.fileAccount] ?? nil, request: request,
                known: known, values: values)
        }
    }

    public var investmentsSummary: String {
        let accounts = base?.investmentAccounts ?? []
        let held = accounts.reduce(0) { $0 + $1.securities }
        return "\(values.count(accounts.count, "account")) holding "
            + "\(values.count(held, "security", "securities")). Purser imports what each account "
            + "held day by day, the prices in the file and the account's cash; it does not import "
            + "each buy and sell."
    }

    /// The securities of the file without a ticker, which each need a symbol.
    public var securities: [String] { latest?.securitiesWithoutTicker(request) ?? [] }

    public func choose(_ choice: ImportTargetChoice, for account: ImportInvestments.Account) {
        let name = account.fileAccount
        change { request in
            switch choice {
            case .create:
                request.send(name, to: .create(name: name, type: "brokerage", path: nil))
            case .account(let path): request.send(name, to: .account(path))
            case .leaveOut: request.send(name, to: .leaveOut)
            case .undecided, .createNamed: break
            }
        }
    }

    /// A member's investment accounts that the import leaves out.
    var leftOutInvestments: [String] {
        guard !isAdministrator else { return [] }
        return (base?.investmentAccounts ?? []).map(\.fileAccount)
            .filter { request.target(of: $0) == .leaveOut }
    }

    // MARK: Review

    public var review: ImportReview? {
        guard let counted, let source else { return nil }
        return ImportReview(
            counted.preview, request: request, kind: source.kind,
            startsWithRule: start.uncleared != nil, isStale: isStale, leftOut: leftOutInvestments,
            known: known, values: values)
    }

    public var isNothingNew: Bool { !isStale && (counted?.preview.isNothingNew ?? false) }

    public var nothingNewWords: String {
        counted.map { ImportReview.nothingNew($0.preview, values) } ?? ""
    }

    /// How many transactions the import that was counted adds.
    public var countedTransactions: Int { counted?.preview.newTransactions ?? 0 }

    /// Posts the old rows that were never marked cleared, or lets them wait like the newer ones.
    public func setPostsUncleared(_ posts: Bool) {
        let day = request.uncleared?.before ?? start.uncleared?.before
        change { $0.uncleared = posts ? ImportUnclearedRule(before: day) : nil }
    }

    public func setUnclearedDay(_ day: LedgerDay?) {
        guard let day else { return }
        change { $0.uncleared = ImportUnclearedRule(before: day) }
    }

    public func follow(_ notice: ImportReview.Notice) {
        switch notice.act {
        case .go(let step): go(to: step)
        case .cutOff(let day, let accounts):
            change { request in
                for account in accounts { request.setCutoff(day, of: account) }
            }
        }
    }
}
