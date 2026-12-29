/// What a row of the register lets a person do. The rules are the web's (`RegisterRow.tsx`): what
/// is not offered here the server would refuse.
public struct RowOffers: Hashable, Sendable {
    /// How the row's own fields are saved.
    public enum Edit: Hashable, Sendable {
        /// At once.
        case inPlace
        /// Through a review of what the correction changes.
        case reviewed
    }

    /// Nil when nothing about the row is edited in the table.
    public private(set) var edit: Edit?
    /// Whether the person may give it another category.
    public private(set) var category = false
    /// Why its category stands as it is.
    public private(set) var lock: CategoryLock?
    public private(set) var split = false
    /// Whether the lines of its split open again. A split entered by hand has them, whatever else
    /// of the row can be edited.
    public private(set) var openSplit = false
    public private(set) var removeSplit = false
    public private(set) var confirmCategory = false
    public private(set) var asksModel = false
    public private(set) var post = false
    public private(set) var findTransfer = false
    /// A manual transfer looks for the transfer the bank sent.
    public private(set) var findBankTransfer = false
    public private(set) var unlinkTransfer = false
    public private(set) var void = false
    public private(set) var restore = false
    public private(set) var delete = false
    public private(set) var markPaid = false
    /// Enter, Override and Skip, of a scheduled transaction's occurrence.
    public private(set) var occurrence = false
    public private(set) var acceptAdjustment = false
    public private(set) var unmerge: String?
    public private(set) var reverseValueChange = false
    public private(set) var duplicate = false

    public init(_ row: RegisterTransaction, canWrite: Bool = true) {
        lock = CategoryLock(row)
        guard canWrite else { return }
        let isVoided = row.void != nil
        let isPosted = row.status == "posted"
        let isPending = row.status == "pending"
        let isExpected = row.status == "expected"
        let isSettled = isPosted || isPending
        let isSplit = row.splitLines > 0
        let isWaiting = row.waitingForBank
        /// A row Purser or a trade made, whose category nobody picks.
        let isFixed =
            row.securitiesTrade || row.valueChange || row.startingBalance || row.openingBalance
        let isPlain = !isSplit && row.merge == nil && !row.isTransfer && !isFixed
        /// A manual transaction, or a transfer entered by hand, that no bank row has joined.
        let isUnscheduled =
            row.scheduleID == nil && (isExpected || row.isHandEntry && isWaiting)
        let isEditableTransfer = row.transferEditable && (isExpected || isPending)
        /// An occurrence that was entered in the register.
        let isEntered = isPending && row.scheduleID != nil && !row.isTransfer && !isSplit

        if !isVoided {
            if isEditableTransfer || isEntered || isUnscheduled && row.isHandEntry {
                edit = .inPlace
            } else if isPosted, !isFixed, !row.balanceAdjustment {
                edit = .reviewed
            }
        }
        category = lock == nil && !isSplit && row.status != "void"
        let isOrdinary = isPlain && !row.balanceAdjustment && !isVoided
        split = isOrdinary && isSettled && row.amount?.isZero == false
        openSplit = isSplit && !isVoided && (isSettled || edit != nil)
        // The server removes the split of no planned row.
        removeSplit = isSplit && !isVoided && isSettled
        confirmCategory =
            isOrdinary && isPending && !row.isUncategorized && row.origin == "import"
            && ["ai", "rule", "deterministic"].contains(row.categorySource)
        asksModel = isOrdinary && isSettled && !isWaiting
        post = isPending && !isWaiting && !isVoided && ["human", "agent"].contains(row.origin)
        findTransfer =
            isOrdinary && isSettled && row.origin == "import" && row.recommendedTransfer == nil
        findBankTransfer = isEditableTransfer && isPending && !isVoided
        unlinkTransfer = row.hasLinkedOriginals && !isVoided
        void =
            isSettled && !isVoided && !isSplit && row.merge == nil && !isFixed
            && !row.balanceAdjustment
            && (!row.isTransfer || row.transferEditable)
            && (!isWaiting || row.scheduleID != nil || row.isTransfer)
        restore = isVoided
        delete = isUnscheduled && !isVoided
        occurrence = isExpected && row.scheduleID != nil
        markPaid = occurrence || isUnscheduled && !isVoided || isEntered && isWaiting
        acceptAdjustment = row.reviewReason == "reconciliation_adjustment"
        unmerge = row.merge?.mergeID
        reverseValueChange =
            row.valueChange && isPosted && row.amount?.isZero == false && !row.hasLinkedOriginals
        // A loan payment's interest is no part of what a new row can say.
        duplicate =
            !isVoided && !isFixed && !isSplit && row.merge == nil && row.amount != nil
            && row.remainderAmount == nil
    }

    /// The label of the command that asks the model.
    public static func askTitle(uncategorized: Bool) -> String {
        uncategorized ? "Send to AI for Categorization" : "Recategorize with AI"
    }
}

extension RegisterTransaction {
    /// Entered by a person or an agent and not posted yet. A transfer counts only while it is
    /// expected: once it is pending its two sides are bank rows' to join.
    var isHandEntry: Bool {
        scheduleID == nil && (origin == "human" || origin == "agent")
            && (status == "expected" || status == "pending" && !isTransfer)
    }

    var isUncategorized: Bool {
        if isTransfer || securitiesTrade { return false }
        let path = categoryPath ?? ""
        return path.isEmpty || path.split(separator: ".").last == "uncategorized"
    }

    /// What the category field holds for the row.
    var categoryValue: String {
        if isTransfer, let other = transferAccountPath { return "[\(other)]" }
        return securitiesTrade ? CategoryChoice.securitiesTrade : categoryPath ?? ""
    }
}

/// Why a row's category is not the person's to pick, and what corrects it.
public struct CategoryLock: Hashable, Sendable {
    public let name: String
    public let reason: String
    public let correction: String

    init?(_ row: RegisterTransaction) {
        if row.void != nil {
            self.init(
                "Voided", "It counts zero, and no sync brings it back.",
                "Restore it to change it.")
        } else if row.merge != nil {
            self.init(
                "Matched",
                "This bank transaction is part of a split on another account, which counts its "
                    + "money.",
                "Undo the match to bring it back as a row of its own.")
        } else if row.valueChange {
            self.init(
                row.moneyPutIn ? "Money put in" : "Value change",
                row.moneyPutIn
                    ? "Money put into this asset that no tracked account paid."
                    : "A change in this asset's value.",
                "To correct it, undo it and record the right figure.")
        } else if row.openingBalance {
            self.init(
                "Opening balance",
                "What the account held when the imported file began, as the file states it. It is "
                    + "neither spending nor income.",
                "To correct the account's balance, reconcile it to a statement.")
        } else if row.startingBalance {
            self.init(
                "Starting balance",
                "What the account held before its first transaction, taken from the balance the "
                    + "bank reported. It is neither spending nor income. Purser lowers it by "
                    + "itself when older history is imported.",
                "To correct the account's balance, reconcile it to a statement.")
        } else if row.balanceAdjustment {
            self.init(
                "Balance adjustment",
                "Purser posted this after a sync so the account's cash plus its holdings equal "
                    + "the balance the broker reported (for example a buy the broker never sent "
                    + "as a transaction). It is neither spending nor income.",
                "Turn the balance true-up off in the account's settings to stop future ones.")
        } else if row.securitiesTrade, row.securitiesTradeLocked {
            self.init(
                "Securities trade",
                "The cash of a securities trade. It moves with the trade.",
                "To correct it, reverse the trade instead of editing this row.")
        } else {
            return nil
        }
    }

    private init(_ name: String, _ reason: String, _ correction: String) {
        self.name = name
        self.reason = reason
        self.correction = correction
    }
}
