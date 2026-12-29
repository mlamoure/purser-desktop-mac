import Foundation

/// A scheduled transaction as `GET /schedules` lists it. Codes stay as the server writes them, so
/// one this release does not know is kept and not lost in an edit.
public struct Schedule: Decodable, Hashable, Sendable, Identifiable {
    public var id: String
    public var accountID: String
    /// The other account of a transfer.
    public var otherAccountID: String?
    public var payee: String?
    public var memo: String?
    public var categoryPath: String?
    public var currency: String
    /// `active`, `paused` or `ended`.
    public var status: String
    public var rule: RepeatRule
    public var start: LedgerDay
    public var endsOn: LedgerDay?
    public var isOnce: Bool
    public var nextDue: LedgerDay?
    public var dateType: String
    /// `auto_post`, or `wait_for_match`.
    public var entering: String
    /// `fixed` or `estimated`.
    public var amountType: String
    public var amount: Money?
    public var estimateBasis: String?
    public var paymentAmount: String?
    public var laterEstimate: String?
    public var laterWindow: Int?
    public var amountMatch: String
    public var withinAmount: Money?
    public var withinPercent: Money?
    public var matchDays: Int
    public var payeeMatch: String
    public var bankTexts: [BankText]
    public var lines: [ScheduleLine]
    public var onDifference: String
    public var differenceTarget: String?

    public var isTransfer: Bool { otherAccountID != nil }
    public var isEnded: Bool { status == "ended" }

    private enum CodingKeys: String, CodingKey {
        case id, payee, memo, currency, status, amount, lines
        case accountID = "account_id"
        case otherAccountID = "counterparty_account_id"
        case categoryPath = "category_path"
        case rule = "rrule"
        case start = "dtstart"
        case endsOn = "ends_on"
        case isOnce = "once"
        case nextDue = "next_due"
        case dateType = "date_type"
        case entering = "autopost_policy"
        case amountType = "amount_type"
        case estimateBasis = "estimate_basis"
        case paymentAmount = "payment_amount"
        case laterEstimate = "later_estimate"
        case laterWindow = "later_window"
        case amountMatch = "amount_match"
        case withinAmount = "within_amount"
        case withinPercent = "within_percent"
        case matchDays = "match_days"
        case payeeMatch = "payee_match"
        case bankTexts = "payee_match_texts"
        case onDifference = "on_difference"
        case differenceTarget = "difference_target"
    }

    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: CodingKeys.self)
        id = try keys.decode(String.self, forKey: .id)
        accountID = try keys.decode(String.self, forKey: .accountID)
        otherAccountID = try keys.decodeIfPresent(String.self, forKey: .otherAccountID)
        payee = try keys.decodeIfPresent(String.self, forKey: .payee)
        memo = try keys.decodeIfPresent(String.self, forKey: .memo)
        categoryPath = try keys.decodeIfPresent(String.self, forKey: .categoryPath)
        currency = try keys.decode(String.self, forKey: .currency)
        status = try keys.decode(String.self, forKey: .status)
        rule = RepeatRule(try keys.decode(String.self, forKey: .rule))
        start = try keys.decode(LedgerDay.self, forKey: .start)
        endsOn = try keys.decodeIfPresent(LedgerDay.self, forKey: .endsOn)
        nextDue = try keys.decodeIfPresent(LedgerDay.self, forKey: .nextDue)
        entering = try keys.decode(String.self, forKey: .entering)
        amountType = try keys.decode(String.self, forKey: .amountType)
        amount = try keys.decodeIfPresent(Money.self, forKey: .amount)
        estimateBasis = try keys.decodeIfPresent(String.self, forKey: .estimateBasis)
        paymentAmount = try keys.decodeIfPresent(String.self, forKey: .paymentAmount)
        laterEstimate = try keys.decodeIfPresent(String.self, forKey: .laterEstimate)
        laterWindow = try keys.decodeIfPresent(Int.self, forKey: .laterWindow)
        amountMatch = try keys.decode(String.self, forKey: .amountMatch)
        withinAmount = try keys.decodeIfPresent(Money.self, forKey: .withinAmount)
        withinPercent = try keys.decodeIfPresent(Money.self, forKey: .withinPercent)
        differenceTarget = try keys.decodeIfPresent(String.self, forKey: .differenceTarget)
        // The API gives these a default, so an answer may leave them out.
        isOnce = try keys.decodeIfPresent(Bool.self, forKey: .isOnce) ?? false
        dateType = try keys.decodeIfPresent(String.self, forKey: .dateType) ?? "fixed"
        matchDays = try keys.decodeIfPresent(Int.self, forKey: .matchDays) ?? 3
        payeeMatch = try keys.decodeIfPresent(String.self, forKey: .payeeMatch) ?? "automatic"
        bankTexts = try keys.decodeIfPresent([BankText].self, forKey: .bankTexts) ?? []
        lines = try keys.decodeIfPresent([ScheduleLine].self, forKey: .lines) ?? []
        onDifference = try keys.decodeIfPresent(String.self, forKey: .onDifference) ?? "line"
    }
}

/// A text the bank's words are searched for.
public struct BankText: Codable, Hashable, Sendable {
    public var text: String
    /// Also inside a longer word.
    public var anywhere: Bool

    public init(_ text: String = "", anywhere: Bool = false) {
        self.text = text
        self.anywhere = anywhere
    }

    var trimmed: BankText {
        BankText(text.trimmingCharacters(in: .whitespacesAndNewlines), anywhere: anywhere)
    }

    /// Its letters and digits, which are what the server compares.
    var size: Int { text.count { $0.isLetter || $0.isNumber } }
}

/// One line of the split a matched transaction gets.
public struct ScheduleLine: Decodable, Hashable, Sendable {
    /// A category's path, or `[account path]`. Nil when it is gone.
    public var category: String?
    public var amount: Money
    public var memo: String?
    public var takesDifference: Bool
    public var fromLoanTerms: Bool

    private enum CodingKeys: String, CodingKey {
        case category, amount, memo
        case takesDifference = "takes_difference"
        case fromLoanTerms = "from_loan_terms"
    }

    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: CodingKeys.self)
        category = try keys.decodeIfPresent(String.self, forKey: .category)
        amount = try keys.decode(Money.self, forKey: .amount)
        memo = try keys.decodeIfPresent(String.self, forKey: .memo)
        takesDifference = try keys.decodeIfPresent(Bool.self, forKey: .takesDifference) ?? false
        fromLoanTerms = try keys.decodeIfPresent(Bool.self, forKey: .fromLoanTerms) ?? false
    }
}

/// What `GET /schedules/{id}` adds: the occurrences.
public struct ScheduleOccurrences: Decodable, Hashable, Sendable {
    public var currency: String
    /// Expected, or entered and waiting for the bank.
    public var live: [Occurrence]
    /// Recently matched, 50 at most.
    public var matched: [Occurrence]

    private enum CodingKeys: String, CodingKey {
        case currency
        case live = "instances"
        case matched = "matched_instances"
    }

    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: CodingKeys.self)
        currency = try keys.decode(String.self, forKey: .currency)
        live = try keys.decode([Occurrence].self, forKey: .live)
        matched = try keys.decodeIfPresent([Occurrence].self, forKey: .matched) ?? []
    }
}

/// One date of a schedule. Its ID is that of its transaction.
public struct Occurrence: Decodable, Hashable, Sendable, Identifiable {
    public var id: String
    /// `expected`, `pending` or, once it is matched, `posted`.
    public var status: String
    public var date: LedgerDay
    /// The day the rule gave it.
    public var slot: LedgerDay?
    public var amount: Money?
    /// The person set its amount or date.
    public var isPinned: Bool
    public var isOverdue: Bool
    /// Where its amount comes from.
    public var basis: String
    public var statementBalance: Money?
    public var statementDate: LedgerDay?
    public var minimumDue: Money?
    public var certainty: Certainty?

    /// It is still to come, so there is something to do about it.
    public var isExpected: Bool { status == "expected" }

    private enum CodingKeys: String, CodingKey {
        case status, date, amount, basis, certainty
        case id = "transaction_id"
        case slot = "occurrence_date"
        case isPinned = "pinned"
        case isOverdue = "overdue"
        case statementBalance = "statement_balance"
        case statementDate = "statement_date"
        case minimumDue = "minimum_due"
    }
}

/// How sure an occurrence's amount and date are, and what says so.
public struct Certainty: Decodable, Hashable, Sendable {
    public struct Dimension: Decodable, Hashable, Sendable {
        public var state: String
        public var source: String
        /// A day or a moment.
        public var asOf: String?
        public var note: String?
        public var evidenceValue: String?

        private enum CodingKeys: String, CodingKey {
            case state, source, note
            case asOf = "as_of"
            case evidenceValue = "evidence_value"
        }
    }

    public struct Original: Decodable, Hashable, Sendable {
        public struct Window: Decodable, Hashable, Sendable {
            public var from: LedgerDay?
            public var to: LedgerDay?
            public var count: Int?
        }

        public var amount: Money
        public var amountBasis: String
        public var date: LedgerDay
        public var asOf: String
        public var isBackfilled: Bool
        public var window: Window?

        private enum CodingKeys: String, CodingKey {
            case amount, date, window
            case amountBasis = "amount_basis"
            case asOf = "as_of"
            case isBackfilled = "backfilled"
        }
    }

    public struct Actual: Decodable, Hashable, Sendable {
        public struct Variance: Decodable, Hashable, Sendable {
            public var amount: Money
            public var days: Int
        }

        public var status: String
        public var date: LedgerDay
        public var amount: Money?
        public var variance: Variance?
    }

    public var status: String
    public var isAmountEstimated: Bool
    public var isDateEstimated: Bool
    public var amount: Dimension
    public var date: Dimension
    public var original: Original?
    public var actual: Actual?

    private enum CodingKeys: String, CodingKey {
        case status, amount, date, original, actual
        case isAmountEstimated = "amount_estimated"
        case isDateEstimated = "date_estimated"
    }
}

/// What `POST /schedules/match-preview` answers: the account's recent bank transactions, and
/// whether the form's criteria agree with each.
public struct MatchPreview: Decodable, Hashable, Sendable {
    public struct Row: Decodable, Hashable, Sendable, Identifiable {
        public var id: String
        public var date: LedgerDay
        public var payee: String?
        public var description: String?
        public var amount: Money
        public var textAgrees: Bool
        public var amountAgrees: Bool
        public var dateAgrees: Bool
        public var matches: Bool

        private enum CodingKeys: String, CodingKey {
            case date, payee, description, amount, matches
            case id = "transaction_id"
            case textAgrees = "bank_text_agrees"
            case amountAgrees = "amount_agrees"
            case dateAgrees = "date_agrees"
        }
    }

    /// How the other account of a transfer is looked for.
    public struct TransferText: Decodable, Hashable, Sendable {
        public var accountName: String
        /// A word such as payment or transfer counts too.
        public var transferWords: Bool

        private enum CodingKeys: String, CodingKey {
            case accountName = "account_name"
            case transferWords = "transfer_words"
        }
    }

    public var rows: [Row]
    public var scanned: Int
    public var matched: Int
    public var expectedAmount: Money?
    public var amountLow: Money?
    public var amountHigh: Money?
    public var transferText: TransferText?

    private enum CodingKeys: String, CodingKey {
        case rows, scanned, matched
        case expectedAmount = "expected_amount"
        case amountLow = "amount_low"
        case amountHigh = "amount_high"
        case transferText = "transfer_text"
    }
}
