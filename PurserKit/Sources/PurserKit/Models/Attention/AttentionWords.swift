import Foundation
import PurserAPI

/// Every sentence the page says, in the web app's words. Pure functions over `Values`, so the
/// wording is tested without a window. Buttons are in Title Case, as Mac buttons are.
struct AttentionWords {
    let values: Values
    var currency = Values.unknownCurrency

    // MARK: Values

    func money(_ text: String?, sign: Values.SignStyle = .automatic) -> String {
        values.money(text.flatMap { Money($0) }, currency: currency, sign: sign)
    }

    func day(_ iso: String?) -> String { values.day(iso.flatMap(LedgerDay.init)) }

    /// Without its year where both days of a comparison have the same.
    func day(_ iso: String?, beside other: String?) -> String {
        guard let day = iso.flatMap(LedgerDay.init) else { return Values.missing }
        guard let other = other.flatMap(LedgerDay.init) else { return values.day(day) }
        return values.day(day, .inYear(of: other))
    }

    func days(_ count: Int) -> String { values.count(count, "day", "days") }

    /// The server's headline. It is written for agents too, with amounts as `-11.99` and days as
    /// `2026-12-13`; those are written here like every other value.
    func headline(_ text: String) -> String {
        text.split(separator: " ", omittingEmptySubsequences: false).map { word -> String in
            let start = word.drop { $0 == "(" }
            let core = String(
                start.prefix(start.count - start.reversed().prefix(while: Self.ends).count))
            let shown: String
            if let day = LedgerDay(core) {
                shown = values.day(day)
            } else if core.wholeMatch(of: /[-\u{2212}]?\d+\.\d\d/) != nil {
                shown = money(core.replacing("\u{2212}", with: "-"))
            } else {
                return String(word)
            }
            return word.replacingOccurrences(of: core, with: shown)
        }.joined(separator: " ")
    }

    private static func ends(_ character: Character) -> Bool { "),;:.".contains(character) }

    // MARK: The list

    /// Above the types when nothing counts. Nil while something does.
    static func clear(_ summary: AttentionSummary) -> String? {
        if summary.counted > 0 { return nil }
        let isOpen = summary.types.contains {
            $0.count > 0 && $0.level != "recommended" && $0.level != "done"
        }
        return isOpen ? "Nothing new needs a decision." : "All clear."
    }

    /// What Dismiss All asks, for the types the server dismisses whole.
    static func dismissAll(_ key: String, count: Int) -> (question: String, detail: String)? {
        let one: String
        let yours: (one: String, many: String)
        switch key {
        case "recommended_schedules":
            one = "recommended scheduled transaction"
            yours = ("you can still add it yourself", "you can still add any of them yourself")
        case "category_rules":
            one = "category rule recommendation"
            yours = (
                "you can still create that rule yourself",
                "you can still create any of those rules yourself"
            )
        default: return nil
        }
        return count == 1
            ? ("Dismiss 1 \(one)?", "Purser won't suggest it again; \(yours.one).")
            : ("Dismiss all \(count) \(one)s?", "Purser won't suggest them again; \(yours.many).")
    }

    // MARK: Late bills and unmatched entries

    static func find(_ flow: Flow, entry: Bool) -> String {
        if entry { return "Find Transaction…" }
        return switch flow {
        case .payment: "Find Payment…"
        case .income: "Find Deposit…"
        case .transfer: "Find Transfer…"
        }
    }

    static func settle(_ flow: Flow) -> String {
        switch flow {
        case .payment: "Mark Paid…"
        case .income: "Mark Received…"
        case .transfer: "Record Transfer…"
        }
    }

    static func link(_ flow: Flow, entry: Bool) -> String {
        if entry { return "Link This Transaction" }
        return switch flow {
        case .payment: "Link This Payment"
        case .income: "Link This Deposit"
        case .transfer: "Link This Transfer"
        }
    }

    /// `expected Dec 1, 2026 · 12 days ago`
    func due(_ bill: Bill) -> String {
        let when = "\(bill.isEntry ? "dated" : "expected") \(day(bill.row.date))"
        return "\(when) · \(days(bill.row.agingDays)) ago"
    }

    /// What settled a row that was no longer open.
    func settled(_ name: String, by found: Components.Schemas.ResolutionOut?) -> String {
        let tail = "Nothing was changed."
        let amount = found?.amount.map { money($0) }
        switch found?.kind.value1 {
        case .matched:
            let what = [found?.payee, found?.description].compactMap(\.self).first { !$0.isEmpty }
            let facts = [amount, found?.date.map { day($0) }].compactMap(\.self)
            let shown = facts.isEmpty ? "" : " (\(facts.joined(separator: ", ")))"
            let auto = found?.auto == true ? " automatically" : ""
            return "\(name) was already matched to \(what ?? "a bank transaction")\(shown)\(auto). "
                + tail
        case .posted:
            let facts = [amount, found?.date.map { "on \(day($0))" }].compactMap(\.self)
            let shown = facts.isEmpty ? "" : ": \(facts.joined(separator: " "))"
            return "\(name) was already recorded as paid\(shown). \(tail)"
        case .skipped: return "\(name) was already skipped. \(tail)"
        case .cancelled: return "\(name) was already cancelled. \(tail)"
        case .removed: return "\(name): its schedule changed and no longer plans it. \(tail)"
        case .changed, nil: return "\(name) changed since this page loaded. \(tail)"
        }
    }

    /// `2 days later`, `3 days earlier`, `same day`
    func apart(_ count: Int) -> String {
        if count == 0 { return "same day" }
        return "\(days(abs(count))) \(count > 0 ? "later" : "earlier")"
    }

    /// `same amount`, or how far the bank's is from the expected one, with its sign.
    func differs(_ difference: String) -> String {
        if Money(difference)?.isZero ?? true { return "same amount" }
        return "differs by \(money(difference, sign: .always))"
    }

    /// `Bank transactions within 30 days of Nov 10, 2026`
    func reach(_ count: Int, of iso: String) -> String {
        count == 0
            ? "Bank transactions dated \(day(iso))"
            : "Bank transactions within \(days(count)) of \(day(iso))"
    }

    // MARK: Suggestions

    static func source(_ source: String) -> String {
        switch source {
        case "account_added": "New account"
        case "confirm": "Your confirm"
        case "mark": "Your mark"
        default: Values.plainWords(source)
        }
    }

    static let strengthHelp =
        "A heuristic evidence score, not a probability that the suggestion is correct."

    /// `Pattern strength 82/100`, from `0.82`.
    static func strength(_ confidence: String?) -> String? {
        guard let value = confidence.flatMap({ Money($0) }) else { return nil }
        return "Pattern strength \(rounded(value.decimal * 100))/100"
    }

    /// How far a bank row is from what was scheduled: `$587.13 less (55%) · 1 day early`. A quarter
    /// of the amount or more is large, as the server has it.
    func difference(_ pair: RowPair) -> (text: String, isLarge: Bool) {
        let expected = Money(pair.expectedAmount)?.size ?? 0
        let more = (Money(pair.postedAmount)?.size ?? 0) - expected
        let percent = expected.isZero ? nil : Self.rounded(more.magnitude * 100 / expected)
        var text = "Same amount"
        if !more.isZero {
            text = "\(money("\(more.magnitude)")) \(more > 0 ? "more" : "less")"
            if let percent, percent >= 10 { text += " (\(values.percent(percent)))" }
        }
        if let due = LedgerDay(pair.expectedDate), let posted = LedgerDay(pair.postedDate),
            due != posted
        {
            let late = posted.ordinal - due.ordinal
            text += " · \(days(abs(late))) \(late < 0 ? "early" : "late")"
        }
        return (text, percent.map { $0 >= 25 } ?? false)
    }

    /// Why the matcher asked instead of confirming, when it changes what to check.
    static func reason(_ reason: String?, label: String) -> String? {
        switch reason {
        case "ambiguous": "Another bank transaction looks just as likely."
        case "payee":
            "Purser isn't sure this is \(label). The bank's text doesn't name it the same way."
        case "price_changed":
            "The amount changed: the bank posted a different amount than expected."
        case "recommend":
            "A certain match. Waiting for your approval because matching is set to Recommend."
        default: nil
        }
    }

    /// `Would mark 4 rows now`, or that nothing would yet.
    func ruleCount(_ count: Int) -> String {
        count == 0
            ? "Nothing to mark now; the rule would mark the next one"
            : "Would mark \(values.count(count, "row", "rows")) now"
    }

    /// `2 days before the bank transaction`
    func fromRow(_ count: Int) -> String {
        if count == 0 { return "the same day as the bank transaction" }
        return "\(days(abs(count))) \(count < 0 ? "before" : "after") the bank transaction"
    }

    /// Why "Link these automatically" is on.
    func repeats(_ reason: Components.Schemas.LinkReasonOut) -> String? {
        var parts: [String] = []
        if reason.linkedBefore > 0 {
            let times = values.count(reason.linkedBefore + 1, "time", "times")
            parts.append("You've linked this \(times)")
        }
        if reason.wouldLink > 0 {
            let more = values.count(reason.wouldLink, "more pair", "more pairs")
            parts.append("\(parts.isEmpty ? "It" : "it") would link \(more) now")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "; ") + "."
    }

    static func rounded(_ value: Decimal) -> Int {
        NSDecimalNumber(decimal: value.rounded(to: 0)).intValue
    }
}

extension Money {
    /// The amount without its sign.
    fileprivate var size: Decimal { decimal.magnitude }
}

/// Which way the money of a planned row goes.
public enum Flow: Hashable, Sendable {
    case payment, income, transfer
}

/// A scheduled row beside a bank row, to compare.
struct RowPair: Hashable {
    let expectedAmount: String
    let expectedDate: String
    let postedAmount: String
    let postedDate: String

    init(scheduled: JSONValue, bank: JSONValue) {
        expectedAmount = scheduled.text("expected_amount") ?? "0"
        expectedDate = scheduled.text("expected_date") ?? ""
        postedAmount = bank.text("posted_amount") ?? "0"
        postedDate = bank.text("posted_date") ?? ""
    }

    init(expectedAmount: String, expectedDate: String, postedAmount: String, postedDate: String) {
        self.expectedAmount = expectedAmount
        self.expectedDate = expectedDate
        self.postedAmount = postedAmount
        self.postedDate = postedDate
    }
}

/// A row that waits for its bank transaction: a planned one that is late, or an entry a person or
/// a schedule recorded.
struct Bill: Hashable {
    let row: Components.Schemas.UnmatchedOut
    let isEntry: Bool

    var id: String { row.transactionId }

    var name: String {
        [row.description, row.payee].compactMap(\.self).first { !$0.isEmpty }
            ?? (isEntry ? "Entry" : "Expected payment")
    }

    var flow: Flow {
        switch row.flow?.value1 {
        case .income: .income
        case .transfer: .transfer
        default: .payment
        }
    }

    /// One of a series, which is skipped; any other is cancelled.
    var isRecurring: Bool { row.scheduleId != nil && row.oneTime != true }
}
