import Foundation
import PurserAPI

/// The types that are not suggestions: planned rows, accounts to review, what was done
/// automatically, problems and prices.
extension AttentionModel {
    /// What a type shows under its heading.
    struct GroupBody {
        var items: [AttentionItem] = []
        var message: AttentionSection.Message?
        var isReading = false
        var more = 0
    }

    func body(of type: AttentionSummary.Entry) -> GroupBody {
        switch type.body {
        case .bills, .entries:
            let isEntry = type.body == .entries
            return body(rows, "the \(isEntry ? "unmatched entries" : "late bills")") { rows in
                rows.filter {
                    $0.attention?.value1 == (isEntry ? .unmatchedEntry : .lateBill)
                        && (account == nil || $0.accountId == account)
                }.map { billItem(Bill(row: $0, isEntry: isEntry), type.key) }
            }
        case .review:
            return body(review, "the accounts") { review in
                review.accounts.filter { account == nil || $0.accountId == account }
                    .compactMap { reviewItem($0, type.key) }
            }
        case .otherUncategorized:
            return body(review, "the transactions") { otherItem($0.uncategorizedOther, type) }
        case .done:
            var body = body(confirmed, "what was confirmed automatically") { doneItems($0, type) }
            if body.message == nil {
                if case .failed(let error) = attached {
                    body.message = failed("what was confirmed automatically", error)
                }
            }
            return body
        case .connections:
            return body(connections, "the bank connections") { connectionItems($0, type.key) }
        case .closedRules:
            return body(rules, "the rules") { rules in
                rules.filter { $0.state == "active" && $0.targetClosed == true }
                    .map { closedRuleItem($0, type.key) }
            }
        case .merges:
            return body(merges, "the split entries") { groups in
                groups.filter { account == nil || $0.accountId == account }
                    .flatMap { mergeItems($0, type.key) }
            }
        case .prices:
            return body(portfolio, "the holdings") { portfolio in
                portfolio.accounts.filter { account == nil || $0.accountId == account }
                    .compactMap { priceItem($0, type.key) }
            }
        case .suggestions: return suggestions(type)
        case .none: return GroupBody()
        }
    }

    private func body<T>(_ read: Load<T>, _ what: String, _ items: (T) -> [AttentionItem])
        -> GroupBody
    {
        switch read {
        case .loading:
            GroupBody(
                message: .init(text: "Loading \(what)…", canTryAgain: false), isReading: true)
        case .failed(let error): GroupBody(message: failed(what, error))
        case .ready(let value): GroupBody(items: items(value))
        }
    }

    func failed(_ what: String, _ error: PurserError) -> AttentionSection.Message {
        .init(text: "Could not load \(what). \(ErrorWords(error).sentence)", canTryAgain: true)
    }

    // MARK: Names and amounts

    /// An account by its id or its path.
    func account(_ key: String?) -> Components.Schemas.AccountOut? {
        guard let key else { return nil }
        return accounts.first { $0.id == key || $0.path == key }
    }

    func accountName(_ key: String?) -> String {
        account(key)?.name ?? names.name(key ?? "")
    }

    /// The words for what is on an account: its currency is the amounts'.
    func words(on key: String?) -> AttentionWords {
        AttentionWords(values: values, currency: currency(on: key))
    }

    /// Of an account by its id or its path, or the one that all accounts have.
    func currency(on key: String?) -> String { currencies[key] ?? currencies.shared() }

    func amount(_ text: String?, on key: String?, estimated: Bool = false) -> AttentionItem.Amount?
    {
        guard let money = text.flatMap({ Money($0) }) else { return nil }
        let currency = currency(on: key)
        return .init(
            text: estimated
                ? values.estimate(money, currency: currency)
                : values.money(money, currency: currency),
            spoken: values.spokenMoney(money, currency: currency, estimated: estimated),
            isNegative: money.isNegative)
    }

    func side(
        _ name: String, date: String, beside other: String, text: String, amount text2: String?,
        on key: String?, estimated: Bool = false
    ) -> AttentionItem.Comparison.Side {
        let amount = amount(text2, on: key, estimated: estimated)
        return .init(
            name: name, date: words().day(date, beside: other), text: text,
            amount: amount?.text ?? Values.missing, spokenAmount: amount?.spoken ?? "not known",
            isNegative: amount?.isNegative ?? false)
    }

    // MARK: Late bills and unmatched entries

    /// The row behind an item of planned rows.
    func bill(_ item: String) -> Bill? {
        rows.value?.first { "row:\($0.transactionId)" == item }.map {
            Bill(row: $0, isEntry: $0.attention?.value1 == .unmatchedEntry)
        }
    }

    private func billItem(_ bill: Bill, _ type: String) -> AttentionItem {
        let row = bill.row
        var item = AttentionItem("row:\(bill.id)", type: type, title: bill.name)
        item.links = [bill.id]
        item.facts = [row.accountName, words().due(bill)].compactMap(\.self)
            .joined(separator: " · ")
        item.amount = amount(
            row.amount, on: row.accountId, estimated: row.amountEstimated == true)
        if row.amountEstimated == true || row.dateEstimated == true {
            item.badges.append(.init(text: "Estimate", tone: .warning))
        }
        if row.scheduleStatus == "paused" {
            item.badges.append(.init(text: "Scheduled transaction paused", tone: .quiet))
        }
        if let account = row.accountId { item.place = .row(account: account, transaction: bill.id) }

        // Only a late bill can be paid without a bank row, and only where no bank feeds the
        // account: an unmatched entry waits for its row.
        if !bill.isEntry, row.connected == false {
            item.buttons.append(
                .init(action: .settle, title: AttentionWords.settle(bill.flow), isDefault: true))
        } else {
            item.buttons.append(
                .init(
                    action: .find, title: AttentionWords.find(bill.flow, entry: bill.isEntry),
                    isDefault: true))
        }
        if bill.isEntry {
            if row.accountId != nil {
                item.buttons.append(.init(action: .editEntry, title: "Edit Entry"))
            }
            return item
        }
        item.buttons.append(
            .init(action: .menu, title: "Change Expected Date", choices: dateChoices()))
        item.menu.append(
            .init(
                action: .skip,
                title: bill.isRecurring ? "Skip This Payment…" : "Cancel Planned Payment…"))
        if bill.isRecurring, row.scheduleId != nil {
            item.menu.append(.init(action: .editSchedule, title: "Edit Schedule…"))
        }
        item.menu.append(.init(action: .remind, title: "Remind Me Tomorrow"))
        if let place = item.place {
            item.menu.append(.init(action: .go(place), title: "Open in Register"))
        }
        return item
    }

    private func dateChoices() -> [AttentionItem.Button] {
        let days: [(String, Int)] = [("Today", 0), ("Tomorrow", 1), ("In One Week", 7)]
        let fixed = days.compactMap { title, count in
            today.map {
                AttentionItem.Button(
                    action: .move(to: $0.adding(days: count)),
                    title: "\(title) (\(values.day($0.adding(days: count))))")
            }
        }
        return fixed + [.init(action: .chooseDate, title: "Choose Date…")]
    }

    // MARK: Accounts to review

    private func reviewItem(_ row: Components.Schemas.ReviewAccountSummary, _ type: String)
        -> AttentionItem?
    {
        let isUncategorized = type == "uncategorized"
        let count = isUncategorized ? row.uncategorized : row.reconciliationAdjustments
        guard count > 0 else { return nil }
        var item = AttentionItem("review:\(type):\(row.accountId)", type: type, title: row.name)
        item.links = [row.accountId]
        item.facts =
            isUncategorized
            ? "\(count) with no category"
            : values.count(count, "reconciliation adjustment", "reconciliation adjustments")
        item.place = .review(account: row.accountId)
        item.buttons = [
            .init(
                action: .go(.review(account: row.accountId)), title: "Open in Register",
                isDefault: true)
        ]
        return item
    }

    private func otherItem(
        _ other: Components.Schemas.UncategorizedOther, _ type: AttentionSummary.Entry
    ) -> [AttentionItem] {
        guard type.count > 0 else { return [] }
        var item = AttentionItem("other", type: type.key, title: type.title)
        // The numbers are of every account, so they are left out when one is chosen.
        if account == nil {
            let words = words()
            item.title = values.count(other.count, "transaction", "transactions")
            item.facts = "\(words.day(other.oldestDate)) to \(words.day(other.newestDate))"
        }
        let place = AttentionPlace.search(other.q, account: account)
        item.place = place
        item.buttons = [.init(action: .go(place), title: "Show Them", isDefault: true)]
        item.menu = [
            .init(action: .snoozeOther, title: "Snooze 30 Days"),
            .init(action: .hideOther, title: "Don't Show This Again"),
        ]
        return [item]
    }

    // MARK: Done for you

    /// Newest first. There is nothing to decide, so none has a default button.
    private func doneItems(
        _ confirmed: [Components.Schemas.RuleConfirmedOut], _ type: AttentionSummary.Entry
    ) -> [AttentionItem] {
        var items = confirmed.map { ($0.decidedAt, confirmedItem($0, type.key)) }
        for row in attached.value ?? [] {
            var item = AttentionItem(
                "done:\(row.suggestionId)", type: type.key, title: row.label)
            item.links = [row.suggestionId]
            let words = words(on: row.accountId)
            item.facts =
                "\(row.accountName) · \(words.day(row.postedDate)) · matched to the split of "
                + words.day(row.splitDate)
            item.amount = amount(row.postedAmount, on: row.accountId)
            item.buttons = [
                .init(
                    action: .detach, title: "Undo",
                    help: "The bank transaction comes back as it was and is never matched to "
                        + "this split entry again automatically")
            ]
            items.append((row.decidedAt, item))
        }
        return items.sorted { $0.0 > $1.0 }.map(\.1)
    }

    private func confirmedItem(_ row: Components.Schemas.RuleConfirmedOut, _ type: String)
        -> AttentionItem
    {
        var item = AttentionItem("done:\(row.matchId)", type: type, title: row.label)
        item.links = [row.matchId]
        let words = words(on: row.accountId)
        let pair = RowPair(
            expectedAmount: row.expectedAmount, expectedDate: row.expectedDate,
            postedAmount: row.postedAmount, postedDate: row.postedDate)
        let difference = words.difference(pair)
        item.facts = "\(row.accountName) · \(words.day(row.postedDate)) · \(difference.text)"
        item.amount = amount(row.postedAmount, on: row.accountId)
        item.comparison = .init(
            sides: [
                side(
                    "Scheduled", date: row.expectedDate, beside: row.postedDate, text: row.label,
                    amount: row.expectedAmount, on: row.accountId),
                side(
                    "Bank", date: row.postedDate, beside: row.expectedDate,
                    text: row.postedDescription ?? "", amount: row.postedAmount,
                    on: row.accountId),
            ], difference: difference.text, isLarge: difference.isLarge)
        item.buttons = [.init(action: .sendToReview, title: "Send to Review")]
        return item
    }

    // MARK: Problems

    private func connectionItems(
        _ connections: [Components.Schemas.InventoryConnectionOut], _ type: String
    ) -> [AttentionItem] {
        func item(_ id: String, _ title: String, _ message: String?, _ todo: String)
            -> AttentionItem
        {
            var item = AttentionItem("bank:\(id)", type: type, title: title)
            item.facts = message ?? todo
            if message != nil { item.lines = [.plain(todo)] }
            item.place = .connections
            item.buttons = [
                .init(action: .go(.connections), title: "Repair in Connections…", isDefault: true)
            ]
            return item
        }
        return connections.enumerated().flatMap { index, connection in
            let id = connection.connectionId ?? "\(index)"
            var items: [AttentionItem] = []
            if let refused = connection.accessRefused {
                items.append(
                    item(
                        "\(id)-access", "SimpleFIN Bridge", refused,
                        "Sign in again at SimpleFIN Bridge."))
            }
            for (index, login) in connection.logins.enumerated() {
                guard let action = login.action?.value1 else { continue }
                let todo =
                    switch action {
                    case .repair: "Repair it in Purser's Connections settings."
                    case .simplefinBridge: "Sign in again at SimpleFIN Bridge."
                    default: "Plaid no longer has this link: link it again in Connections."
                    }
                items.append(
                    item(
                        "\(id)-\(login.connId ?? "\(index)")",
                        login.institution ?? "Unknown bank", login.issue?.message, todo))
            }
            return items
        }
    }

    private func closedRuleItem(_ rule: Components.Schemas.RuleOut, _ type: String)
        -> AttentionItem
    {
        let target = rule.action.drop { "-> [".contains($0) }.prefix { $0 != "]" }
        var item = AttentionItem(
            "rule:\(rule.id)", type: type, title: "Rule \(rule.predicate)")
        item.links = [rule.id]
        item.facts = "Sends rows to \(accountName(String(target))), which is closed"
        item.lines = [.plain("Reopen the account or change the rule.")]
        item.place = .rules
        item.buttons = [
            .init(action: .go(.rules), title: "Open Rules…", isDefault: true),
            .init(
                action: .go(.account(account(String(target))?.id ?? "")), title: "Open Account",
                isEnabled: account(String(target)) != nil),
        ]
        return item
    }

    // MARK: Split entries to match

    private func mergeItems(_ group: Components.Schemas.SplitEntriesOut, _ type: String)
        -> [AttentionItem]
    {
        var items: [AttentionItem] = []
        let waiting = AttentionPlace.notCleared(account: group.accountId)
        if let undone = group.undone, !undone.isEmpty {
            var item = AttentionItem(
                "undone:\(group.accountId)", type: type, title: group.accountName)
            item.links = [group.accountId]
            let matches = values.count(undone.count, "match", "matches")
            item.facts =
                "The bank changed a pending transaction, which undid \(matches) this week"
            item.lines = [
                .plain(
                    "The split entries wait again. When the posted transaction arrives, match them "
                        + "in the account's register.")
            ]
            item.place = waiting
            item.buttons = [
                .init(action: .go(waiting), title: "Open in Register", isDefault: true)
            ]
            items.append(item)
        }
        for combination in group.combinations ?? [] {
            items.append(mergeItem(combination, group, type))
        }
        return items
    }

    private func mergeItem(
        _ combination: Components.Schemas.CombinationOut,
        _ group: Components.Schemas.SplitEntriesOut, _ type: String
    ) -> AttentionItem {
        let row = combination.row
        let words = words(on: group.accountId)
        var item = AttentionItem(
            "merge:\(row.transactionId)", type: type,
            title: row.description ?? "Bank transaction")
        item.links = [group.accountId, row.transactionId]
        let entries = values.count(combination.entries.count, "split entry", "split entries")
        item.facts = "\(group.accountName) · \(words.day(row.date)) · \(entries)"
        item.amount = amount(row.amount, on: group.accountId)
        if combination.samePayee {
            item.badges = [.init(text: "Same payee", tone: .quiet)]
        }
        let status = values.choice(.transactionStatus, row.status).lowercased()
        item.tables = [
            .init(
                headers: ["", "Date", "What", "Amount"],
                rows: [
                    [
                        "Bank transaction", words.day(row.date),
                        "\(row.description ?? Values.missing) (\(status))", words.money(row.amount),
                    ]
                ]
                    + combination.entries.map { entry in
                        let name =
                            [entry.payee, entry.memo].compactMap(\.self).first { !$0.isEmpty }
                            ?? "Split"
                        return [
                            "Split entry", words.day(entry.date),
                            "\(name) (\(words.fromRow(entry.daysFromRow)))",
                            words.money(entry.amount),
                        ]
                    }, amounts: [3])
        ]
        item.lines = [
            .plain(
                "Entries total \(words.money(combination.total)) · Difference from the bank "
                    + "transaction " + words.money(combination.difference))
        ]
        let register = AttentionPlace.account(group.accountId)
        item.place = register
        item.buttons = [
            .init(action: .review, title: "Review…", isDefault: true),
            .init(action: .go(register), title: "Open in Register"),
        ]
        return item
    }

    /// What P6's merge sheet opens with ticked.
    public func merge(_ item: String) -> (
        account: String, row: String, entries: [(transaction: String, line: Int)]
    )? {
        for group in merges.value ?? [] {
            for combination in group.combinations ?? []
            where "merge:\(combination.row.transactionId)" == item {
                return (
                    group.accountId, combination.row.transactionId,
                    combination.entries.map { ($0.transactionId, $0.line) }
                )
            }
        }
        return nil
    }

    // MARK: Stale prices

    private func priceItem(_ account: Components.Schemas.PortfolioAccountOut, _ type: String)
        -> AttentionItem?
    {
        let id = "prices:\(account.accountId)"
        // One that was priced here stays, with what was saved.
        let lines = account.lines.filter {
            $0.stalePrice || savedPrices["\(id):\($0.symbol)"] != nil
        }
        guard !lines.isEmpty else { return nil }
        var item = AttentionItem(id, type: type, title: account.name)
        item.links = [account.accountId]
        let words = AttentionWords(values: values, currency: account.currency)
        item.facts = lines.map(\.symbol).joined(separator: ", ")
        item.prices = lines.map { line in
            .init(
                symbol: line.symbol,
                facts: "\(words.money(line.marketValue)) at the price of "
                    + words.day(line.priceAsOf), status: savedPrices["\(id):\(line.symbol)"])
        }
        if lines.allSatisfy({ savedPrices["\(id):\($0.symbol)"] != nil }) {
            item.status = "Recorded price for \(item.facts)."
        }
        let holdings = AttentionPlace.holdings(account: account.accountId)
        item.place = holdings
        item.buttons = [.init(action: .go(holdings), title: "Open Holdings")]
        return item
    }

    /// The last day a price can be of.
    public var lastPriceDay: LedgerDay? { portfolio.value.flatMap { LedgerDay($0.asOf) } }
}
