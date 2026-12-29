import Foundation

/// A register row in words: what each cell shows, in the web's words (`RegisterRow.tsx`). It draws
/// nothing and decides nothing about colour.
public struct RegisterRowWords: Hashable, Sendable {
    /// A quiet word after the payee, with what it means.
    public struct Tag: Hashable, Sendable {
        public let label: String
        /// Why it is there, and what ends it.
        public let why: String
        public var needsAttention = false
    }

    public struct ScheduleMark: Hashable, Sendable {
        public let id: String
        /// `Paid Rent (monthly)`
        public let title: String
        public let why: String
    }

    /// The payee; for a transfer its other account.
    public let name: String
    /// The person's memo, never the bank's text. For a transfer its payee and memo.
    public let secondLine: String?
    public let schedule: ScheduleMark?
    public let tags: [Tag]
    public let category: String
    /// What the category cell means, where the words alone do not say.
    public let categoryHelp: String?
    /// The row has no category yet.
    public let isUncategorized: Bool
    public let amount: String
    /// `was -$4.50`, for a voided row, whose own amount is zero.
    public let was: String?
    public let isMoneyIn: Bool
    /// The row was voided, or stands for one that was: it counts for nothing.
    public let isVoided: Bool
    public let balance: String?
    public let mark: ClearedMark?

    private let spokenAmount: String
    private let day: String

    public init(_ row: RegisterTransaction, in context: RegisterContext) {
        let values = context.values
        let currency = context.currency
        isMoneyIn = row.isMoneyIn
        isVoided = row.void != nil || row.status == "void"
        let transfer = row.transferName(in: context)
        name =
            transfer ?? [row.payee, row.description].lazy.compactMap { $0?.nonblank }.first
            ?? Values.missing
        secondLine =
            transfer.map { row.transferSecondLine(besides: $0) } ?? row.memo?.nonblank
        schedule = Self.schedule(row)
        tags = Self.tags(row, in: context)
        (category, categoryHelp, isUncategorized) = Self.category(row, in: context)
        let sign: Values.SignStyle = row.isMoneyIn ? .always : .automatic
        amount = values.money(row.amount, currency: currency, sign: sign)
        was = row.void?.amount.map { "was \(values.money($0, currency: currency))" }
        balance = row.balance.map { values.money($0, currency: currency) }
        mark = ClearedMark(row, in: context)
        spokenAmount = values.spokenMoney(row.amount, currency: currency, sign: sign)
        day = values.day(row.date, .long)
    }

    /// The row as VoiceOver reads it: the payee, the amount, the day, the mark, then the rest.
    public var spoken: String {
        var parts = [name, spokenAmount, day]
        if let mark { parts.append(mark.state.words) }
        parts.append(category)
        if let secondLine { parts.append(secondLine) }
        if let was { parts.append(was) }
        if let schedule { parts.append(schedule.title) }
        parts += tags.map(\.label)
        if let balance { parts.append("balance \(balance)") }
        return parts.joined(separator: ", ")
    }

    // MARK: Parts

    private static func schedule(_ row: RegisterTransaction) -> ScheduleMark? {
        guard let schedule = row.schedule else { return nil }
        // A bank row that paid an occurrence, or an occurrence posted as paid.
        let isPaid = row.scheduleID == nil || row.status == "posted"
        let why =
            row.schedulePinned
            ? "You edited this occurrence: the schedule's changes leave it alone."
            : isPaid
                ? "This row paid one of the schedule's occurrences."
                : "One of the schedule's occurrences."
        return ScheduleMark(
            id: schedule.id,
            title: "\(isPaid ? "Paid" : "Expected from") \(schedule.name) (\(schedule.cadence))",
            why: why)
    }

    private static func tags(_ row: RegisterTransaction, in context: RegisterContext) -> [Tag] {
        var tags: [Tag] = []
        if row.void != nil {
            tags.append(
                Tag(
                    label: "Void",
                    why: "It counts zero, and no sync brings it back. Restore undoes it."))
        } else if row.status == "void" {
            tags.append(Tag(label: "Void", why: "It counts zero."))
        }
        if row.status == "expected" {
            if row.scheduleID != nil {
                tags.append(
                    Tag(
                        label: "Expected",
                        why: "Expected from a scheduled transaction; not in the balance yet"))
            } else if !row.isManual {
                tags.append(
                    Tag(
                        label: "Expected",
                        why: context.hasFeed
                            ? "Not in the balance until the bank's transaction matches it"
                            : "Not in the balance yet"))
            }
        }
        if row.needsReview { tags.append(review(row.reviewReason)) }
        if let entry = row.splitEntry.flatMap(splitEntry) { tags.append(entry) }
        if row.splitUnbacked, row.splitEntry == nil {
            tags.append(
                Tag(
                    label: "no bank transaction yet",
                    why: "An account line of this split is a split entry still waiting for its "
                        + "account's bank transaction. When it arrives Purser matches it, or "
                        + "offers it in Needs attention.",
                    needsAttention: true))
        }
        return tags
    }

    private static func review(_ reason: String?) -> Tag {
        let (label, why): (String, String) =
            switch reason {
            case "uncategorized":
                (
                    "Needs review: no category",
                    "A bank transaction with no category. Give it one and it no longer needs "
                        + "review."
                )
            case "reconciliation_adjustment":
                (
                    "Needs review: reconciliation adjustment",
                    "The difference a reconcile posted. Change its category or split it to "
                        + "explain it, or accept it as it is."
                )
            default: ("Needs review", "")
            }
        return Tag(label: label, why: why, needsAttention: true)
    }

    /// What a split's line waits for in the account it books to, or why it waits for nothing.
    private static func splitEntry(_ state: String) -> Tag? {
        switch state {
        case "waiting":
            Tag(
                label: "waiting for its bank transaction",
                why: "This split's line counts on this account now. When this account's own bank "
                    + "transaction arrives, Purser matches it to the entry when certain, or you "
                    + "match the two.")
        case "kept":
            Tag(
                label: "kept",
                why: "Kept as it is: the bank feed will not send a transaction for it. Undo "
                    + "Keep in the split editor takes it back.")
        case "covered_by_starting_balance":
            Tag(
                label: "covered by the starting balance",
                why: "Dated before the account's starting balance, which already counts it: no "
                    + "bank transaction will match it.")
        case "before_feed":
            Tag(
                label: "before the bank feed",
                why: "Dated before this account's bank feed began: no bank transaction will "
                    + "come for it, and the balance true-up corrects the account.")
        case "no_feed":
            Tag(
                label: "no bank feed",
                why: "This account has no bank feed, so the entry is its record here.")
        case "follows_balance":
            Tag(
                label: "follows the balance",
                why: "This account follows the balance its bank feed reports: the line counts "
                    + "here and each sync keeps the account on that balance. A bank transaction of "
                    + "exactly this amount still matches it.")
        case "imported":
            Tag(
                label: "imported",
                why: "Imported with the account's history, not entered by a person: no bank "
                    + "transaction is waited for.")
        default: nil
        }
    }

    private static func category(
        _ row: RegisterTransaction, in context: RegisterContext
    ) -> (words: String, help: String?, isUncategorized: Bool) {
        if row.void != nil { return ("Voided", row.void?.note?.nonblank, false) }
        if let merge = row.merge {
            let covers = merge.covers.map { cover in
                [
                    cover.payee?.nonblank ?? cover.memo?.nonblank ?? "Split",
                    context.day(cover.date),
                    context.values.money(cover.amount, currency: context.currency),
                ].joined(separator: " ")
            }
            return (
                "Matched", covers.isEmpty ? nil : "covers: \(covers.joined(separator: " + "))",
                false
            )
        }
        if let (words, help) = fixedCategory(row) { return (words, help, false) }
        if row.splitLines > 0 {
            if let own = row.splitAccountPath, own != context.accountPath {
                return ("Split from \(context.names.name(own))", nil, false)
            }
            return (row.splitLabel(context.names), nil, false)
        }
        let value =
            row.isTransfer
            ? "[\(row.transferAccountPath ?? "")]"
            : row.securitiesTrade ? CategoryChoice.securitiesTrade : row.categoryPath ?? ""
        if value.isEmpty || value.split(separator: ".").last == "uncategorized" {
            return ("Uncategorized", nil, true)
        }
        let words = context.names.category(value, moneyIn: row.isMoneyIn)
        // A loan payment is a transfer that also books its interest to a category.
        guard row.isTransfer, let rest = row.remainderAmount, let path = row.categoryPath else {
            return (words, nil, false)
        }
        let part = context.values.money(rest, currency: context.currency)
        return (
            words,
            "Split loan payment: \(part) \(context.names.name(path)). Both bank legs stay exact; "
                + "this interest/fee remainder books to the category.", false
        )
    }

    /// Rows Purser made, whose category nobody picks.
    private static func fixedCategory(_ row: RegisterTransaction) -> (String, String)? {
        if row.valueChange {
            return row.moneyPutIn
                ? ("Money put in", "Money put into this asset that no tracked account paid.")
                : ("Value change", "A change in this asset's value.")
        }
        if row.openingBalance {
            return (
                "Opening balance",
                "What the account held when the imported file began, as the file states it. It is "
                    + "neither spending nor income."
            )
        }
        if row.startingBalance {
            return (
                "Starting balance",
                "What the account held before its first transaction, taken from the balance the "
                    + "bank reported. It is neither spending nor income."
            )
        }
        if row.balanceAdjustment {
            return (
                "Balance adjustment (invested cash)",
                "Purser posted this after a sync so the account's cash plus its holdings equal "
                    + "the balance the broker reported. It is neither spending nor income."
            )
        }
        return nil
    }
}

extension RegisterTransaction {
    public var isMoneyIn: Bool { amount.map { !$0.isNegative && !$0.isZero } ?? false }

    /// Entered by a person or an agent, not by a bank, a file or a schedule.
    var isManual: Bool { scheduleID == nil && (origin == "human" || origin == "agent") }

    /// The payee, for type-to-select and for naming the row in a sentence.
    public func title(in context: RegisterContext) -> String {
        transferName(in: context) ?? payee?.nonblank ?? description?.nonblank ?? Values.missing
    }

    /// A transfer goes by its other account. One that is part of a split or a merge keeps its
    /// payee: its category says what it is.
    fileprivate func transferName(in context: RegisterContext) -> String? {
        guard isTransfer, let other = transferAccountPath, splitLines == 0, merge == nil else {
            return nil
        }
        return PathNames.transfer(context.names.name(other), moneyIn: isMoneyIn)
    }

    /// Its payee and memo, without what only repeats the name.
    fileprivate func transferSecondLine(besides name: String) -> String? {
        var said: Set = [name.lowercased()]
        let parts = [payee, memo].compactMap { $0?.nonblank }.filter {
            said.insert($0.lowercased()).inserted
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

extension String {
    /// Nil for a text of nothing but spaces.
    var nonblank: String? {
        let text = trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
