import Foundation
import PurserAPI

/// The items of the suggestions: matches to confirm, transfers, splits, and what Purser recommends.
extension AttentionModel {
    typealias Item = AttentionItem

    /// The cards a type reads, in the server's order and without repeats: a page read a moment
    /// later can hold one again.
    func suggestions(_ type: AttentionSummary.Entry) -> GroupBody {
        var body = GroupBody()
        for kind in type.kinds where Suggestion.kinds.contains(kind.kind) {
            let pages = cards.filter { $0.key.kind == kind.kind }.sorted {
                $0.key.page < $1.key.page
            }
            var seen: Set<String> = []
            var read: [Suggestion] = []
            for (_, load) in pages {
                switch load {
                case .loading: body.isReading = true
                case .failed(let error): body.message = failed("the suggestions", error)
                case .ready(let cards): read += cards.filter { seen.insert($0.id).inserted }
                }
            }
            if pages.isEmpty { body.isReading = true }
            body.items +=
                kind.kind == "match"
                ? matchItems(read, type.key) : read.map { item($0, type.key) }
            let full = read.count == pages.count * CardPage.size
            if full, kind.count > read.count { body.more += kind.count - read.count }
        }
        if body.isReading, body.items.isEmpty, body.message == nil {
            body.message = .init(text: "Loading suggestions…", canTryAgain: false)
        }
        return body
    }

    /// Every suggestion that is read.
    var allCards: [Suggestion] { cards.values.flatMap { $0.value ?? [] } }

    static func id(of card: Suggestion) -> String {
        guard card.kind == "match" else { return "card:\(card.id)" }
        // The pair and not the card: taking back Not This One files a new card for the same two.
        let draft = card.draft
        return "match:\(draft.text("expected_id") ?? ""):\(draft.text("posted_id") ?? "")"
    }

    /// The suggestion behind an item, also one that was just decided.
    func card(_ item: String) -> Suggestion? {
        allCards.first { Self.id(of: $0) == item } ?? decided[item]?.card
    }

    func item(_ card: Suggestion, _ type: String) -> Item {
        var item = Item(Self.id(of: card), type: type, title: headline(card))
        item.links = [card.id]
        switch card.kind {
        case "transfer_pair": transfer(card, &item)
        case "split_backing": splitEntry(card, &item)
        case "split": split(card, &item)
        case "trade_rule": tradeRule(card, &item)
        case "sign_change": signChange(card, &item)
        default: schedule(card, &item)
        }
        return item
    }

    private func headline(_ card: Suggestion) -> String {
        let draft = card.draft
        let account =
            draft.text("account") ?? draft.text("account_id") ?? draft.text("from_account")
        return words(on: account).headline(card.headline)
    }

    private func badges(_ card: Suggestion) -> [Item.Badge] {
        var badges = [Item.Badge(text: AttentionWords.source(card.source), tone: .quiet)]
        if let strength = AttentionWords.strength(card.confidence) {
            badges.append(.init(text: strength, tone: .quiet, help: AttentionWords.strengthHelp))
        }
        if card.seenCount > 1 {
            badges.append(
                .init(
                    text: "Checked \(card.seenCount) times", tone: .quiet,
                    help: "Detector checks, not independent transactions."))
        }
        return badges
    }

    private func rejections(never: String) -> [Item.Button] {
        [
            .init(action: .snooze, title: "Snooze 30 Days"),
            .init(action: .reject(.exact), title: "Reject This One", isDestructive: true),
            .init(action: .reject(.counterparty), title: never, isDestructive: true),
        ]
    }

    // MARK: Matches

    /// A scheduled row beside its bank row.
    func matchItem(_ card: Suggestion, _ type: String) -> Item {
        let draft = card.draft
        let label = draft.text("label") ?? headline(card)
        var item = Item(Self.id(of: card), type: type, title: label)
        item.links = [card.id, draft.text("expected_id"), draft.text("posted_id")]
            .compactMap(\.self)
        let account = draft.text("account")
        let difference = words(on: account).difference(RowPair(scheduled: draft, bank: draft))
        item.facts = "\(accountName(of: draft)) · \(difference.text)"
        item.amount = amount(draft.text("posted_amount"), on: account)
        item.badges = [matchBadge(draft, isLarge: difference.isLarge)]
        item.comparison = .init(
            sides: [
                scheduledSide(draft, beside: draft.text("posted_date") ?? ""),
                bankSide(draft, beside: draft.text("expected_date") ?? ""),
            ], difference: difference.text, isLarge: difference.isLarge)
        if let reason = AttentionWords.reason(draft.text("reason"), label: label) {
            item.lines.append(.quiet(reason))
        }
        record(draft, on: &item)
        item.buttons = [
            .init(action: .accept, title: "Confirm Match", isDefault: true),
            .init(action: .reject(.exact), title: "Not This One"),
        ]
        addPlace(of: card, to: &item)
        return item
    }

    func accountName(of draft: JSONValue) -> String {
        draft.text("account_name") ?? accountName(draft.text("account_id") ?? draft.text("account"))
    }

    func scheduledSide(_ draft: JSONValue, beside other: String) -> Item.Comparison.Side {
        side(
            "Scheduled", date: draft.text("expected_date") ?? "", beside: other,
            text: draft.text("note") ?? draft.text("label") ?? "",
            amount: draft.text("expected_amount"), on: draft.text("account"),
            estimated: draft.flag("amount_estimated"))
    }

    func bankSide(_ draft: JSONValue, beside other: String) -> Item.Comparison.Side {
        side(
            "Bank", date: draft.text("posted_date") ?? "", beside: other,
            text: draft.text("posted_description") ?? "", amount: draft.text("posted_amount"),
            on: draft.text("account"))
    }

    private func matchBadge(_ draft: JSONValue, isLarge: Bool) -> Item.Badge {
        let isSame = draft.money("variance")?.isZero ?? false
        return switch draft.text("reason") {
        case "ambiguous": .init(text: "Competing match", tone: .warning)
        case "payee": .init(text: "Check bank text", tone: .warning)
        case "price_changed": .init(text: "Price changed", tone: .warning)
        case "recommend" where isSame: .init(text: "Amount and payee match", tone: .good)
        default:
            isSame
                ? .init(text: "Same amount", tone: .good)
                : .init(text: "Amount differs", tone: isLarge ? .warning : .quiet)
        }
    }

    /// What Confirm Match records the bank row as: its lines, or its one category.
    private func record(_ draft: JSONValue, on item: inout Item) {
        guard
            let match = proposed.value?.first(where: {
                $0.expectedId == draft.text("expected_id")
                    && $0.postedId == draft.text("posted_id")
            })
        else { return }
        let words = words(on: draft.text("account"))
        let posted = draft.money("posted_amount")?.decimal ?? 0
        guard let lines = match.recordedLines, !lines.isEmpty else {
            if let category = match.recordedCategory {
                item.lines.append(
                    .plain("Recorded as \(names.category(category, moneyIn: posted > 0))"))
            }
            return
        }
        var rows = lines.map { line in
            [
                target(line.target, moneyIn: posted > 0),
                line.difference.map {
                    "\(words.money($0, sign: .always)) from \(words.money(line.scheduledAmount))"
                } ?? "", words.money(line.amount),
            ]
        }
        let placed = lines.reduce(Decimal(0)) { $0 + (Money($1.amount)?.decimal ?? 0) }
        if placed != posted {
            rows.append(["Left to place", "", words.money("\(posted - placed)")])
        }
        item.tables.append(
            .init(
                title: match.asksFirst == true ? "Recorded as (asks you first)" : "Recorded as",
                headers: ["Category", "Difference", "Amount"], rows: rows, amounts: [2]))
    }

    /// A split line's category with its parents, or the account it moves money to.
    private func target(_ target: String, moneyIn: Bool) -> String {
        target.hasPrefix("[")
            ? names.category(target, moneyIn: moneyIn) : names.withParents(target)
    }

    /// The matches Confirm N with Small Differences takes: nothing argues against them.
    var smallMatches: [Suggestion] {
        allCards.filter { card in
            guard card.kind == "match", !isDecided(Self.id(of: card)),
                competitors[card.id]?.value?.flatMap(\.self) == nil,
                !["payee", "price_changed", "ambiguous"].contains(card.draft.text("reason") ?? "")
            else { return false }
            return !words().difference(RowPair(scheduled: card.draft, bank: card.draft)).isLarge
        }
    }

    // MARK: Transfers and split entries

    private func transfer(_ card: Suggestion, _ item: inout Item) {
        let draft = card.draft
        let (from, to) = (draft.text("from_account"), draft.text("to_account"))
        let amount = draft.money("amount")
        let (left, came) = (
            draft.text("outgoing_date") ?? "", draft.text("incoming_date") ?? ""
        )
        item.title = "Possible transfer"
        item.facts =
            "\(accountName(from)) to \(accountName(to)) · \(words().day(left, beside: nil))"
        item.amount = self.amount(amount?.string, on: from)
        item.badges = [.init(text: "Equal and opposite amounts", tone: .quiet)]
        let gap = draft.number("date_gap_days") ?? 0
        item.comparison = .init(
            sides: [
                side(
                    "Leaves \(accountName(from))", date: left, beside: came,
                    text: draft.text("outgoing_description") ?? "",
                    amount: amount?.negated.string, on: from),
                side(
                    "Arrives in \(accountName(to))", date: came, beside: left,
                    text: draft.text("incoming_description") ?? "", amount: amount?.string,
                    on: to),
            ], difference: gap == 0 ? "Same day" : "\(words().days(gap)) apart", isLarge: false)
        item.lines = [
            .quiet(
                "Equal amounts and nearby dates do not prove a transfer. Check both "
                    + "transactions' bank text; purchases, refunds and investment allocations can coincide."
            ),
            .quiet(
                "Linking combines these transactions as one transfer. You can unlink it in the "
                    + "account register."),
        ]
        item.buttons = [.init(action: .link, title: "Link as Transfer…", isDefault: true)]
        item.menu = [
            .init(action: .snooze, title: "Snooze 30 Days"),
            .init(
                action: .reject(.exact), title: "Not a Transfer", isDestructive: true,
                help: "Never link these two transactions automatically — no rule or keyword will"),
        ]
        addPlace(of: card, to: &item)
    }

    private func splitEntry(_ card: Suggestion, _ item: inout Item) {
        let draft = card.draft
        let account = draft.text("account")
        let rows = draft.list("rows")
        let split = draft.text("split_date") ?? ""
        let entry = draft.money("line_amount")?.negated.string
        item.title = draft.text("payee") ?? "Split entry"
        item.facts =
            "\(accountName(account)) · bank transaction for the split entry of "
            + words().day(split)
        item.amount = amount(entry, on: account)
        item.comparison = .init(
            sides: [
                side(
                    "Split entry", date: split, beside: rows.first?.text("date") ?? "",
                    text: "From \(accountName(draft.text("split_account")))", amount: entry,
                    on: account)
            ]
                + rows.map {
                    side(
                        "Bank", date: $0.text("date") ?? "", beside: split,
                        text: values.choice(.transactionStatus, $0.text("status")),
                        amount: $0.text("amount"), on: account)
                },
            difference: rows.count > 1
                ? "The bank transactions add up to the entry" : "Same amount",
            isLarge: false)
        item.lines = [
            .quiet(
                rows.count > 1
                    ? "These bank transactions arrived together and add up to the entry exactly. "
                        + "Match them and the money counts once."
                    : "Its amount is exactly the entry's. Match it and the money counts once "
                        + "instead of twice.")
        ]
        item.buttons = [
            .init(
                action: .link, title: "Match to the Split Entry…", isDefault: true,
                help: "The bank transaction becomes the split entry's record on that account, "
                    + "without changing the split"),
            .init(
                action: .reject(.exact), title: "Not This One",
                help: "Remembered: this bank transaction is never matched to that split entry, by "
                    + "a card or on its own"),
        ]
        item.menu = [.init(action: .snooze, title: "Snooze 30 Days")]
        addPlace(of: card, to: &item)
    }

    // MARK: Recommendations

    private func split(_ card: Suggestion, _ item: inout Item) {
        let draft = card.draft
        let account = draft.text("account")
        let words = words(on: account)
        let moneyIn = !(draft.money("amount")?.isNegative ?? true)
        item.title = "Split \(draft.text("payee") ?? "this transaction")"
        item.facts = "\(accountName(account)) · \(words.day(draft.text("date")))"
        item.amount = amount(draft.text("amount"), on: account)
        item.badges = badges(card)
        if draft.text("schedule_id") != nil {
            var line = "The lines of the schedule \(draft.text("schedule") ?? "")"
            if let difference = draft.money("difference"), !difference.isZero {
                line += ", \(words.money(difference.string)) different"
            }
            item.lines = [.quiet(line)]
        } else if let last = draft.text("template_amount") {
            item.lines = [.quiet("Last time \(words.money(last))")]
        }
        item.tables = [
            .init(
                headers: ["Line", "Backed by", "Amount"],
                rows: draft.list("lines").map { line in
                    let target = line.text("target") ?? ""
                    let backing = line.list("backing_ids").count
                    let rows =
                        backing == 0
                        ? "none yet"
                        : values.count(backing, "bank transaction", "bank transactions")
                    return [
                        [self.target(target, moneyIn: moneyIn), line.text("memo")]
                            .compactMap(\.self).joined(separator: " · "),
                        target.hasPrefix("[") ? rows : "", words.money(line.text("amount")),
                    ]
                }, amounts: [2])
        ]
        item.buttons = [
            .init(action: .accept, title: "Split Like This", isDefault: true),
            .init(action: .editFirst, title: "Edit First…"),
        ]
        item.menu = rejections(never: "Never for This Payee…")
        addPlace(of: card, to: &item)
    }

    private func tradeRule(_ card: Suggestion, _ item: inout Item) {
        let account = accountName(card.draft.text("account"))
        let rule = SuggestedTradeRule(draft: card.draft, account: account)
        item.title = "Securities trades on \(account)"
        item.facts = rule.condition
        item.badges = badges(card)
        item.lines = [
            .plain("On \(account): \(rule.condition) · \(rule.direction.words) → Securities trade")
        ]
        if let count = card.evidenceSummary.number("projected_matches") {
            item.lines.append(.plain(words().ruleCount(count)))
        }
        addEvidence(card, ("marked row", "marked rows"), to: &item)
        item.buttons.insert(
            .init(
                action: .accept, title: "Create Draft Rule", isDefault: true,
                help: "Creates the rule as a draft; activating it is the next step"), at: 0)
        item.buttons.insert(.init(action: .editFirst, title: "Edit & Accept…"), at: 1)
        item.menu = rejections(never: "Never for This Account…")
    }

    private func schedule(_ card: Suggestion, _ item: inout Item) {
        let draft = card.draft
        let account = draft.text("account")
        let words = words(on: account)
        let isEstimate = draft.text("amount_type") == "estimated"
        item.title = draft.text("name") ?? item.title
        let cadence = card.evidenceSummary.text("cadence")
        item.facts = [cadence.map(Self.capitalized), accountName(account)].compactMap(\.self)
            .joined(separator: " · ")
        item.amount = amount(draft.text("amount"), on: account, estimated: isEstimate)
        item.badges = badges(card)
        addEvidence(card, ("occurrence", "occurrences"), to: &item)
        let shown = "\(isEstimate ? "about " : "")\(words.money(draft.text("amount")))"
        item.lines.append(
            .quiet(
                "Creates an active scheduled transaction on \(accountName(account)); no payment is "
                    + "sent. First date: \(words.day(draft.text("dtstart"))). Amount: \(shown)"
                    + "\(earlier(card, words)). Pause or edit it from Bills & income."))
        item.buttons =
            [
                .init(action: .accept, title: "Create Scheduled Transaction", isDefault: true),
                .init(action: .editFirst, title: "Edit First…"),
            ] + item.buttons
        item.menu = rejections(never: "Never for This Payee…")
    }

    private static func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    /// `, was $120.00`, or what the charges before the latest were between.
    private func earlier(_ card: Suggestion, _ words: AttentionWords) -> String {
        guard card.draft.text("amount_type") != "estimated",
            let range = card.evidenceSummary["earlier_amount_range"],
            let low = range.money("low"), let high = range.money("high"),
            let latest = card.draft.money("amount")
        else { return "" }
        if low != high {
            return ", earlier \(words.money(low.string)) to \(words.money(high.string))"
        }
        return low == latest ? "" : ", was \(words.money(low.string))"
    }

    private func signChange(_ card: Suggestion, _ item: inout Item) {
        let draft = card.draft
        let count = draft.number("count") ?? 0
        let account = draft.text("account_id") ?? draft.text("account")
        let words = words(on: account)
        item.title = accountName(account)
        let rows = values.count(count, "transaction", "transactions")
        item.facts = "The bank re-sent \(rows) with the opposite sign"
        var text =
            "Purser already had \(count == 1 ? "it" : "them"). The bank may have changed how it "
            + "signs amounts on this account, so new transactions there may be landing backwards."
        if let skipped = draft.number("skipped"), skipped > 0 {
            text += " \(values.count(skipped, "copy", "copies")) skipped."
        }
        if let imported = draft.number("imported"), imported > 0 {
            text +=
                " \(values.count(imported, "copy", "copies")) of a pending transaction imported, "
                + "as usual."
        }
        let pairs = draft.list("pairs")
        item.tables = [
            .init(
                headers: ["Date", "Bank sent before", "Bank sends now"],
                rows: pairs.map { pair in
                    let voided = pair.flag("voided") ? " (you voided this one; skipped)" : ""
                    return [
                        words.day(pair.text("date")), words.money(pair.text("was")),
                        words.money(pair.text("now")) + voided,
                    ]
                }, amounts: [1, 2])
        ]
        item.lines = [.plain(text)]
        if count > pairs.count { item.lines.append(.quiet("And \(count - pairs.count) more.")) }
        let turn = draft.flag("feed_invert") ? "turn off" : "turn on"
        item.lines.append(
            .plain(
                "What to do: check this account's new transactions. If the bank now sends every "
                    + "kind of transaction with the opposite sign, \(turn) “The bank sends amounts "
                    + "with the opposite sign” in the account's feed settings, then correct any "
                    + "new transaction that landed backwards."))
        item.buttons = [.init(action: .accept, title: "Acknowledge", isDefault: true)]
        if let id = self.account(account)?.id {
            item.place = .account(id)
            item.buttons.append(
                .init(action: .go(.feedSettings(account: id)), title: "Bank Feed Settings…"))
        }
    }

    // MARK: Evidence

    /// `3 occurrences from Sep 1 to Nov 1 · $15.99 · monthly`, what to watch for, and the
    /// occurrences themselves when they are asked for.
    private func addEvidence(
        _ card: Suggestion, _ noun: (one: String, many: String), to item: inout Item
    ) {
        let summary = card.evidenceSummary
        let words = words(on: card.draft.text("account"))
        let count = summary.number("count") ?? 0
        var text = count > 0 ? values.count(count, noun.one, noun.many) : "No history"
        if let first = summary.text("first"), let last = summary.text("last") {
            text +=
                first == last
                ? " on \(words.day(first))" : " from \(words.day(first)) to \(words.day(last))"
        }
        if let range = summary["amount_range"], let low = range.text("low"),
            let high = range.text("high")
        {
            text += " · \(words.money(low))" + (low == high ? "" : " to \(words.money(high))")
        }
        if let cadence = summary.text("cadence") { text += " · \(cadence)" }
        item.lines.append(.quiet(text))
        if let warning = summary.text("warning") { item.lines.append(.warning(warning)) }
        if summary.flag("price_changed") {
            item.lines.append(
                .warning(
                    "Recent amount changed to \(words.money(summary.text("latest_amount"))). "
                        + "Verify the current price before creating a schedule."))
        }
        if let note = summary.text("note") { item.lines.append(.plain("Agent's note: \(note)")) }

        let id = Self.id(of: card)
        item.buttons.append(
            .init(
                action: .evidence,
                title: evidence[id] == nil ? "Show Evidence" : "Hide Evidence"))
        switch evidence[id] {
        case nil: break
        case .loading: item.lines.append(.quiet("Loading evidence…"))
        case .failed(let error): item.lines.append(.warning(ErrorWords(error).sentence))
        case .ready(let evidence): show(evidence, of: count, card, words, on: &item)
        }
    }

    private func show(
        _ evidence: JSONValue, of total: Int, _ card: Suggestion, _ words: AttentionWords,
        on item: inout Item
    ) {
        let rows = evidence.list("occurrences")
        guard !rows.isEmpty else {
            item.lines.append(.quiet("No occurrence history attached."))
            return
        }
        let account = account(card.draft.text("account"))?.id
        item.tables.append(
            .init(
                title: total > rows.count
                    ? "The latest \(rows.count) of \(total) occurrences" : "Evidence",
                headers: ["Date", "Amount"],
                rows: rows.map { [words.day($0.text("date")), words.money($0.text("amount"))] },
                amounts: [1],
                places: rows.map { row in
                    guard let account, let id = row.text("transaction_id") else { return nil }
                    return .row(account: account, transaction: id)
                }))
        if let gaps = evidence["gaps"], let median = gaps.number("median_days") {
            var text = "Typical gap \(words.days(median))"
            if let misses = gaps.number("misses"), misses > 0 { text += " · \(misses) skipped" }
            if let odd = gaps.number("out_of_bucket"), odd > 0 { text += " · \(odd) irregular" }
            if let cv = evidence["amount"]?.money("cv") {
                text += " · amount variability \(AttentionWords.rounded(cv.decimal * 100))%"
            }
            item.lines.append(.quiet(text))
        }
        if let strength = AttentionWords.strength(card.confidence) {
            item.lines.append(.quiet("\(strength): \(AttentionWords.strengthHelp)"))
        }
    }

    // MARK: Where the rows are

    /// The rows behind a card, each in its account's register. Rows of one account that are the
    /// same payment twice, as a match's are, open as one: the bank's.
    private func addPlace(of card: Suggestion, to item: inout Item) {
        let draft = card.draft
        let rows: [(account: String?, row: String?)] =
            switch card.kind {
            case "match": [(draft.text("account"), draft.text("posted_id"))]
            case "transfer_pair":
                [
                    (draft.text("from_account"), draft.text("outgoing_id")),
                    (draft.text("to_account"), draft.text("incoming_id")),
                ]
            case "split": [(draft.text("account"), draft.text("transaction_id"))]
            default:
                [(draft.text("split_account"), draft.text("split_transaction_id"))]
                    + draft.list("rows").map { (draft.text("account"), $0.text("id")) }
            }
        let places = rows.compactMap { row -> (name: String, place: AttentionPlace)? in
            guard let account = account(row.account), let id = row.row else { return nil }
            return (account.name, .row(account: account.id, transaction: id))
        }
        item.place = places.first?.place
        var named: Set<String> = []
        for (name, place) in places where named.insert(name).inserted {
            let title = places.count == 1 ? "Open in Register" : "Open in \(name)"
            item.menu.append(.init(action: .go(place), title: title))
        }
    }
}
