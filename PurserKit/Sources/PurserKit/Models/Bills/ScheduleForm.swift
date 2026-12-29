import Foundation
import PurserAPI

/// The fields of a new or an edited schedule, how one changes another, and what is missing. A port
/// of the web's `ScheduleForm.tsx`; `ScheduleForm+Request` writes what the server gets.
public struct ScheduleForm: Sendable {
    public typealias Account = Components.Schemas.AccountOut

    /// What is edited. Nil for a new one.
    public let existing: Schedule?
    let accounts: [Account]
    let today: LedgerDay

    // MARK: What it is

    /// The account's path. An existing schedule keeps its own.
    public var account: String
    /// A category's path, or `[account path]` for a transfer.
    public var target: String?
    public var payee: String
    public var memo: String
    /// How a card payment is sized: a code, or nil for "By the amount settings".
    public var paymentAmount: String? {
        didSet {
            guard paymentAmount != oldValue else { return }
            // What is owed so far says nothing of the payments after it.
            if paymentAmount == "cycle_to_date" {
                laterEstimate = "none"
            } else if laterEstimate == "none" {
                laterEstimate = "statement_average"
            }
            kindChanged(from: Self.isEstimated(oldValue, amountType))
        }
    }
    public var laterEstimate: String
    /// 1 to 24 statements.
    public var laterWindow: Int
    public var amountType: String {
        didSet { kindChanged(from: Self.isEstimated(paymentAmount, oldValue)) }
    }
    public var estimateBasis: String
    public var amount: Money?
    public var split: ScheduleSplit

    // MARK: When it happens

    public var picker: CadencePicker {
        didSet {
            // Made to happen once, it happens on its next date and not on its first.
            guard picker.cadence == .once, oldValue.cadence != .once, let existing,
                !existing.isOnce
            else { return }
            start = existing.nextDue ?? today
        }
    }
    public var start: LedgerDay
    /// The last day it can fall on, or nil for "Never".
    public var endsOn: LedgerDay?
    public var dateType: String
    public var entersAutomatically: Bool

    // MARK: How Purser matches it

    public var payeeMatch: String {
        didSet { if payeeMatch == "contains", texts.isEmpty { texts = [BankText()] } }
    }
    /// The texts of "Contains any of". One may still be empty.
    public var texts: [BankText]
    public var exactText: String
    public var amountMatch: String
    public var withinAmount: Money?
    public var withinPercent: Money?
    /// 0 to 5.
    public var matchDays: Int

    let openedRule: RepeatRule
    let openedEnd: LedgerDay?
    let openedSplit: ScheduleSplit

    /// A new schedule on the account with this path.
    public init(accounts: [Account], account: String?, today: LedgerDay) {
        self.init(accounts: accounts, existing: nil, account: account, today: today)
    }

    public init(accounts: [Account], existing: Schedule, today: LedgerDay) {
        self.init(
            accounts: accounts, existing: existing,
            account: accounts.first { $0.id == existing.accountID }?.path, today: today)
    }

    private init(accounts: [Account], existing: Schedule?, account: String?, today: LedgerDay) {
        self.accounts = accounts
        self.existing = existing
        self.today = today
        self.account = account ?? Self.open(accounts).first?.path ?? ""
        let other = existing?.otherAccountID.flatMap { id in accounts.first { $0.id == id } }
        target = other.map { "[\($0.path)]" } ?? existing?.categoryPath
        payee = existing?.payee ?? ""
        memo = existing?.memo ?? ""
        paymentAmount = existing?.paymentAmount
        laterEstimate = existing?.laterEstimate ?? "statement_average"
        laterWindow = existing?.laterWindow ?? 6
        amountType = existing?.amountType ?? "fixed"
        estimateBasis = existing?.estimateBasis ?? "rolling_avg_3"
        amount = existing?.amount
        split = existing.map(ScheduleSplit.init) ?? ScheduleSplit()
        picker = existing.map { CadencePicker($0, today: today) } ?? CadencePicker(today: today)
        start = existing?.start ?? today
        endsOn = existing?.endsOn
        dateType = existing?.dateType ?? "fixed"
        entersAutomatically = existing?.entering != "wait_for_match"
        payeeMatch = existing?.payeeMatch ?? "automatic"
        let texts = existing?.bankTexts ?? []
        self.texts = payeeMatch == "contains" ? texts : []
        exactText = payeeMatch == "equals" ? texts.first?.text ?? "" : ""
        amountMatch = existing?.amountMatch ?? "exact"
        withinAmount = existing?.withinAmount
        withinPercent = existing?.withinPercent
        matchDays = existing?.matchDays ?? 3
        openedRule = picker.rule
        openedEnd = existing?.isOnce == true ? nil : endsOn
        openedSplit = split
    }

    // MARK: Choices

    /// The accounts a schedule can be on.
    public var openAccounts: [Account] { Self.open(accounts) }

    private static func open(_ accounts: [Account]) -> [Account] {
        accounts.filter { !$0.isVirtual && $0.closedAt == nil }
    }

    /// The codes the choices offer, each in the web's order; `Values.choice` has their words.
    public static let paymentAmounts = [
        "statement_balance", "cycle_to_date", "minimum_due", "fixed", "current_balance",
    ]
    public static let laterEstimates = [
        "statement_average", "same_cycle_last_year", "fixed", "none",
    ]
    public static let amountTypes = ["fixed", "estimated"]
    public static let dateTypes = ["fixed", "estimated"]
    public static let amountMatches = ["exact", "within", "any"]
    public static let payeeMatches = ["automatic", "contains", "equals"]
    public static let differences = ["line", "category", "ask"]
    public static let mostTexts = 10
    public static let longestText = 200
    public static let longestMemo = 200

    public var estimateBases: [String] {
        ["last", "rolling_avg_3", "rolling_avg_12"]
            + (isTransfer ? ["counterparty_balance"] : [])
    }

    // MARK: What follows from the fields

    public var isOnce: Bool { picker.cadence == .once }
    public var isTransfer: Bool { otherAccount != nil }

    /// The path of a transfer's other account.
    var otherAccount: String? {
        guard let target, target.hasPrefix("["), target.hasSuffix("]") else { return nil }
        return String(target.dropFirst().dropLast())
    }

    /// The credit card it pays.
    public var card: Account? {
        otherAccount.flatMap { path in
            accounts.first { $0.path == path && $0._type == "credit_card" }
        }
    }

    public var currency: String { accounts.first { $0.path == account }?.currency ?? "USD" }

    /// Whether later payments read past statements, so how many is asked.
    public var averagesStatements: Bool {
        paymentAmount != nil && laterEstimate != "fixed" && laterEstimate != "none"
    }

    /// A card payment sized from its statement is an estimate, whatever the amount settings say.
    public var isEstimated: Bool { Self.isEstimated(paymentAmount, amountType) }

    private static func isEstimated(_ payment: String?, _ amountType: String) -> Bool {
        if let payment, payment != "fixed" { return true }
        return amountType == "estimated"
    }

    /// A fixed amount matches itself, an estimated one any amount, until the person says otherwise.
    private mutating func kindChanged(from wasEstimated: Bool) {
        if isEstimated != wasEstimated { amountMatch = isEstimated ? "any" : "exact" }
    }

    /// The last day as the server gets it: something that happens once has none.
    var end: LedgerDay? { isOnce ? nil : endsOn }

    /// The words the bank's text is compared with. A transfer has no payee field, but an agent may
    /// have given it one.
    public var matchedWords: String? {
        let words = isTransfer ? [existing?.payee ?? ""] : [payee, memo]
        return words.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    /// What "automatic" is called: a transfer without a payee is found by its other account.
    public var automaticMatch: String {
        isTransfer && matchedWords == nil ? "Names the other account" : "Looks like the payee"
    }

    /// The bank texts without the empty ones, for the choice that is made.
    var bankTexts: [BankText] {
        switch payeeMatch {
        case "contains": texts.map(\.trimmed).filter { !$0.text.isEmpty }
        case "equals": [BankText(exactText).trimmed].filter { !$0.text.isEmpty }
        default: []
        }
    }

    /// The first thing that is missing, in the order of the form. Nil when it can be saved.
    public var missing: String? {
        if !isTransfer, matchedWords == nil { return "Enter a payee (or a memo) to save." }
        if !isTransfer, split.problem != nil { return "Finish the split to save." }
        if picker.rule.isEmpty { return "Enter the repeat rule to save." }
        if amountMatch == "within", withinAmount == nil, withinPercent == nil {
            return "Enter an amount or a percent to save."
        }
        if payeeMatch != "automatic", bankTexts.isEmpty {
            return "Enter a bank text to save, or choose \(automaticMatch)."
        }
        if bankTexts.contains(where: { $0.anywhere && $0.size < 4 }) {
            return "A text looked for inside a longer word needs at least four letters or digits."
        }
        return nil
    }
}

extension Values {
    /// "Repeats monthly on the 15, until Dec 31, 2026", "Happens once on Jan 2, 2027".
    public func summary(_ form: ScheduleForm) -> String {
        let rule = form.picker.rule
        if rule.isEmpty { return "Repeats by the rule you write." }
        let whole = form.end.map { rule.ending(on: $0) } ?? rule
        return "\(form.isOnce ? "Happens" : "Repeats") \(cadence(whole, start: form.start))"
    }
}
