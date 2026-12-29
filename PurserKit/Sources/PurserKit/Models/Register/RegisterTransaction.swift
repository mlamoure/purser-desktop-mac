import Foundation

/// One row of a register, as `GET /transactions` sends it: only what the register shows or asks.
///
/// Amounts are signed for the account the register is of. A code stays the server's string, so one
/// that a later server adds still reads.
public struct RegisterTransaction: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let date: LedgerDay
    public let payee: String?
    /// The bank's text. The register shows it in the row's history only.
    public let description: String?
    public let memo: String?
    /// `expected`, `pending`, `posted` or `void`.
    public let status: String
    public let origin: String
    /// Signed anew only by `acrossAccounts`.
    public private(set) var amount: Money?
    /// After this row, in date order. The server sends it whatever the order asked for.
    public let balance: Money?
    public let accountPath: String?
    public let categoryPath: String?
    public let transferAccountPath: String?
    public let isTransfer: Bool
    /// What a split loan payment books to its category.
    public let remainderAmount: Money?
    public let splitLines: Int
    public let splitAccountPath: String?
    public let splitUnbacked: Bool
    public let splitBrief: [SplitLine]
    /// Seen from an account a split's line books to: what that entry waits for.
    public let splitEntry: String?
    public let merge: Merge?
    public let waitingForBank: Bool
    /// `cleared`, `pending`, `not_cleared`, or nil when no mark applies.
    public let clearingStatus: String?
    public let clearingDate: LedgerDay?
    /// The mark is a person's, not the bank's.
    public let clearingMarked: Bool
    /// Why it still waits for the bank's row, marked cleared or not.
    public let unmatched: String?
    public let needsReview: Bool
    public let reviewReason: String?
    public let scheduleID: String?
    public let schedulePinned: Bool
    public let schedule: Schedule?
    public let securitiesTrade: Bool
    public let balanceAdjustment: Bool
    public let valueChange: Bool
    public let moneyPutIn: Bool
    public let startingBalance: Bool
    public let openingBalance: Bool
    public let void: Voided?
    /// A transfer entered by hand that no bank row backs: both sides are edited together.
    public let transferEditable: Bool
    /// A transfer linked from bank rows, which come back when it is unlinked.
    public let hasLinkedOriginals: Bool
    /// The cash of a recorded trade, which moves with its trade only.
    public let securitiesTradeLocked: Bool
    /// Who chose the category: `person`, `ai`, `rule`, `deterministic`.
    public let categorySource: String?
    public let recommendedSplit: RecommendedSplit?
    public let recommendedTransfer: TransferPair?

    public struct SplitLine: Decodable, Hashable, Sendable {
        /// A category's path, or `[account path]`.
        public let target: String
        public let amount: Money
        /// An account line that no bank row matches yet.
        public let unbacked: Bool

        enum CodingKeys: CodingKey { case target, amount, unbacked }

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            target = try values.decode(String.self, forKey: .target)
            amount = try values.decode(Money.self, forKey: .amount)
            unbacked = try values.decodeIfPresent(Bool.self, forKey: .unbacked) ?? false
        }
    }

    public struct Schedule: Decodable, Hashable, Sendable {
        public let id: String
        public let name: String
        /// In words: `monthly`, `every 2 weeks`.
        public let cadence: String
    }

    public struct Voided: Decodable, Hashable, Sendable {
        /// What the void took out.
        public let amount: Money?
        public let note: String?
    }

    public struct Merge: Decodable, Hashable, Sendable {
        public struct Cover: Decodable, Hashable, Sendable {
            public let payee: String?
            public let memo: String?
            public let date: LedgerDay?
            public let amount: Money?
        }

        public let covers: [Cover]
        public let mergeID: String?

        enum CodingKeys: String, CodingKey {
            case covers
            case mergeID = "merge_id"
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, date, payee, description, memo, status, origin, amount, balance, merge, unmatched
        case schedule, void
        case accountPath = "account_path"
        case categoryPath = "category_path"
        case transferAccountPath = "transfer_account_path"
        case isTransfer = "is_transfer"
        case remainderAmount = "remainder_amount"
        case splitLines = "split_lines"
        case splitAccountPath = "split_account_path"
        case splitUnbacked = "split_unbacked"
        case splitBrief = "split_brief"
        case splitEntry = "split_entry"
        case waitingForBank = "waiting_for_bank"
        case clearingStatus = "clearing_status"
        case clearingDate = "clearing_date"
        case clearingMarked = "clearing_marked"
        case needsReview = "needs_review"
        case reviewReason = "review_reason"
        case scheduleID = "schedule_id"
        case schedulePinned = "schedule_pinned"
        case securitiesTrade = "securities_trade"
        case balanceAdjustment = "balance_adjustment"
        case valueChange = "value_change"
        case moneyPutIn = "money_put_in"
        case startingBalance = "starting_balance"
        case openingBalance = "opening_balance"
        case transferEditable = "transfer_editable"
        case hasLinkedOriginals = "has_linked_originals"
        case securitiesTradeLocked = "securities_trade_locked"
        case categorySource = "category_source"
        case recommendedSplit = "split_card"
        case recommendedTransfer = "transfer_card"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func flag(_ key: CodingKeys) throws -> Bool {
            try values.decodeIfPresent(Bool.self, forKey: key) ?? false
        }
        id = try values.decode(String.self, forKey: .id)
        date = try values.decode(LedgerDay.self, forKey: .date)
        payee = try values.decodeIfPresent(String.self, forKey: .payee)
        description = try values.decodeIfPresent(String.self, forKey: .description)
        memo = try values.decodeIfPresent(String.self, forKey: .memo)
        status = try values.decode(String.self, forKey: .status)
        origin = try values.decode(String.self, forKey: .origin)
        amount = try values.decodeIfPresent(Money.self, forKey: .amount)
        balance = try values.decodeIfPresent(Money.self, forKey: .balance)
        accountPath = try values.decodeIfPresent(String.self, forKey: .accountPath)
        categoryPath = try values.decodeIfPresent(String.self, forKey: .categoryPath)
        transferAccountPath = try values.decodeIfPresent(String.self, forKey: .transferAccountPath)
        isTransfer = try flag(.isTransfer)
        remainderAmount = try values.decodeIfPresent(Money.self, forKey: .remainderAmount)
        splitLines = try values.decodeIfPresent(Int.self, forKey: .splitLines) ?? 0
        splitAccountPath = try values.decodeIfPresent(String.self, forKey: .splitAccountPath)
        splitUnbacked = try flag(.splitUnbacked)
        splitBrief = try values.decodeIfPresent([SplitLine].self, forKey: .splitBrief) ?? []
        splitEntry = try values.decodeIfPresent(String.self, forKey: .splitEntry)
        merge = try values.decodeIfPresent(Merge.self, forKey: .merge)
        waitingForBank = try flag(.waitingForBank)
        clearingStatus = try values.decodeIfPresent(String.self, forKey: .clearingStatus)
        clearingDate = try values.decodeIfPresent(LedgerDay.self, forKey: .clearingDate)
        clearingMarked = try flag(.clearingMarked)
        unmatched = try values.decodeIfPresent(String.self, forKey: .unmatched)
        needsReview = try flag(.needsReview)
        reviewReason = try values.decodeIfPresent(String.self, forKey: .reviewReason)
        scheduleID = try values.decodeIfPresent(String.self, forKey: .scheduleID)
        schedulePinned = try flag(.schedulePinned)
        schedule = try values.decodeIfPresent(Schedule.self, forKey: .schedule)
        securitiesTrade = try flag(.securitiesTrade)
        balanceAdjustment = try flag(.balanceAdjustment)
        valueChange = try flag(.valueChange)
        moneyPutIn = try flag(.moneyPutIn)
        startingBalance = try flag(.startingBalance)
        openingBalance = try flag(.openingBalance)
        void = try values.decodeIfPresent(Voided.self, forKey: .void)
        transferEditable = try flag(.transferEditable)
        hasLinkedOriginals = try flag(.hasLinkedOriginals)
        securitiesTradeLocked = try flag(.securitiesTradeLocked)
        categorySource = try values.decodeIfPresent(String.self, forKey: .categorySource)
        recommendedSplit = try values.decodeIfPresent(
            RecommendedSplit.self, forKey: .recommendedSplit)
        recommendedTransfer = try values.decodeIfPresent(
            TransferPair.self, forKey: .recommendedTransfer)
    }

    /// The row as a list of every account shows it (the web's `acrossAccountsRow`).
    ///
    /// Read without an account, a transfer comes once, from the account that pays, with its size
    /// as a positive amount: here it is money out of that account. A split's transfer is seen
    /// through its own line, whose amount has its sign already. The server adds a selection up
    /// the same way.
    public var acrossAccounts: RegisterTransaction {
        guard isTransfer, transferAccountPath != nil, splitAccountPath == nil, let amount,
            !amount.isNegative, !amount.isZero
        else { return self }
        var row = self
        row.amount = amount.negated
        return row
    }
}

/// One answer of `GET /transactions`.
public struct RegisterPage: Decodable, Sendable {
    public let items: [RegisterTransaction]
    /// Nil where the request had no count: after a cursor, or with `include_total=false`.
    public let total: Int?
    /// Where the next page begins. Nil at the end, and under any order but newest first.
    public let nextCursor: String?
    public let offset: Int
    /// What the search may have meant, when it found nothing.
    public let didYouMean: String?

    enum CodingKeys: String, CodingKey {
        case items, total, offset
        case nextCursor = "next_cursor"
        case didYouMean = "did_you_mean"
    }
}
