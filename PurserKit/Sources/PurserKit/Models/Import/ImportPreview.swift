import Foundation

// What the server says about a file. One shape for the three kinds: what only a Quicken file has is
// optional. Account and category names of the file are the keys of its maps, exactly as written.

/// What an import would do, as the server counted it for one request.
public struct ImportPreview: Decodable, Hashable, Sendable {
    public struct Span: Decodable, Hashable, Sendable {
        public let start: LedgerDay?
        public let end: LedgerDay?
    }

    public let accounts: [ImportAccount]
    public let categoryDetails: [ImportCategory]
    public let categoriesCreated: [String]
    public let dateRange: Span
    /// Every transaction the commit adds for the same request.
    public let newTransactions: Int
    /// The request to start from.
    let suggestedRequest: JSONValue?

    // A Quicken file's
    public let file: QuickenFile?
    public let warnings: [ImportNote]?
    public let overlaps: [ImportOverlap]?
    public let investments: ImportInvestments?

    enum CodingKeys: String, CodingKey {
        case accounts, file, warnings, overlaps, investments
        case categoryDetails = "category_details"
        case categoriesCreated = "categories_created"
        case dateRange = "date_range"
        case newTransactions = "new_transactions"
        case suggestedRequest = "suggested_request"
    }
}

public struct QuickenFile: Decodable, Hashable, Sendable {
    public let accounts: Int
    public let transactions: Int
}

/// Something the server noticed while it read the file.
public struct ImportNote: Decodable, Hashable, Sendable, Identifiable {
    public let code: String
    public let count: Int
    public let message: String
    public var id: String { code }
}

/// One account of the file.
public struct ImportAccount: Decodable, Hashable, Sendable, Identifiable {
    /// A bank's own export names no account; the server calls its rows this.
    public static let unnamed = "__default__"

    public struct Existing: Decodable, Hashable, Sendable {
        public let id: String
        public let path: String
        /// By `path` or by `name`.
        public let match: String
        public let closed: Bool
        /// Set when the person has to confirm the match.
        public let review: String?
    }

    public struct Mapped: Decodable, Hashable, Sendable {
        public let id: String
        public let path: String
    }

    public struct Created: Decodable, Hashable, Sendable {
        public let name: String
        public let path: String
    }

    public struct Sign: Decodable, Hashable, Sendable {
        /// The amounts look reversed for an account of this type.
        public let suspect: Bool
    }

    public let name: String
    public let type: String
    public let mapped: Mapped?
    public let transactions: Int
    public let counts: ImportCounts
    public let sign: Sign
    public let suggestedPath: String?
    /// The file names it only in transfers.
    public let transfersOnly: Bool
    public let existing: Existing?
    public let willCreate: Created?
    /// The account an earlier import of this file made for it.
    public let foundCreated: String?

    // A Quicken file's
    public let quickenType: String?
    public let suggestedType: String?
    public let closed: Bool?
    public let closedOn: String?
    public let currency: String?
    public let firstDate: String?
    public let lastDate: String?
    public let investment: Bool?
    public let cutoffCheck: ImportCutoffCheck?

    public var id: String { name }
    public var isUnnamed: Bool { name == Self.unnamed }
    public var isInvestment: Bool { investment ?? false }
    public var isClosed: Bool { closed ?? false }
    /// Quicken has a type for it that Purser does not know.
    public var hasUnknownType: Bool { quickenType != nil && suggestedType == nil }

    enum CodingKeys: String, CodingKey {
        case name, type, mapped, transactions, counts, sign, closed, currency, investment
        case suggestedPath = "suggested_path"
        case transfersOnly = "transfers_only"
        case existing = "existing_account"
        case willCreate = "will_create"
        case foundCreated = "found_created"
        case quickenType = "quicken_type"
        case suggestedType = "suggested_type"
        case closedOn = "closed_on"
        case firstDate = "first_date"
        case lastDate = "last_date"
        case cutoffCheck = "cutoff_check"
    }
}

/// How the file and Purser meet on the day before a bank feed starts, and the days the import may
/// stop at.
public struct ImportCutoffCheck: Decodable, Hashable, Sendable {
    public struct Rows: Decodable, Hashable, Sendable {
        public let rows: Int
    }

    public struct Choice: Decodable, Hashable, Sendable, Identifiable {
        public let cutoff: LedgerDay
        public let suggested: Bool
        public let leftOut: Rows
        public let overlap: Rows
        public var id: LedgerDay { cutoff }

        enum CodingKeys: String, CodingKey {
            case cutoff, suggested, overlap
            case leftOut = "left_out"
        }
    }

    public let firstFeedDate: LedgerDay
    public let fileBalance: Money
    public let ledgerBalance: Money
    public let choices: [Choice]

    public var differs: Bool { fileBalance != ledgerBalance }

    enum CodingKeys: String, CodingKey {
        case choices
        case firstFeedDate = "first_feed_date"
        case fileBalance = "file_balance"
        case ledgerBalance = "ledger_balance"
    }
}

/// What becomes of an account's rows.
public struct ImportCounts: Decodable, Hashable, Sendable {
    public let inFile: Int
    public let wouldImport: Int
    public let skippedDedup: Int
    public let skippedCutoff: Int
    public let skippedUnmapped: Int
    public let skippedZeroAmount: Int
    public let skippedScheduled: Int
    public let skippedInvestment: Int
    public let skippedOldUncleared: Int
    public let transfers: Int
    public let oneLegTransfers: Int
    public let promoted: Int
    public let uncleared: Int
    public let oldUnclearedPosted: Int

    /// The rows the import books: every one of the file but those it skips.
    public var toImport: Int {
        inFile - skippedDedup - skippedCutoff - skippedUnmapped - skippedZeroAmount
            - skippedScheduled - skippedInvestment - skippedOldUncleared
    }

    enum CodingKeys: String, CodingKey {
        case transfers, promoted, uncleared
        case inFile = "in_file"
        case wouldImport = "would_import"
        case skippedDedup = "skipped_dedup"
        case skippedCutoff = "skipped_cutoff"
        case skippedUnmapped = "skipped_unmapped"
        case skippedZeroAmount = "skipped_zero_amount"
        case skippedScheduled = "skipped_scheduled"
        case skippedInvestment = "skipped_investment"
        case skippedOldUncleared = "skipped_old_uncleared"
        case oneLegTransfers = "one_leg_transfers"
        case oldUnclearedPosted = "old_uncleared_posted"
    }
}

/// One category of the file.
public struct ImportCategory: Decodable, Hashable, Sendable, Identifiable {
    public struct Target: Decodable, Hashable, Sendable {
        public let path: String
        public let total: Money
        public let exists: Bool
    }

    public struct Existing: Decodable, Hashable, Sendable {
        public let path: String
    }

    public let name: String
    public let entries: Int
    public let total: Money
    /// Where its lines go by its own name. Two when money in and money out go to different places.
    public let resolvesTo: [Target]
    public let existing: Existing?
    /// Why its name cannot become a category.
    public let error: String?

    public var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name, entries, total, error
        case resolvesTo = "resolves_to"
        case existing = "existing_category"
    }
}

/// Months an account already has rows in that this file adds more to.
public struct ImportOverlap: Decodable, Hashable, Sendable, Identifiable {
    public struct Month: Decodable, Hashable, Sendable {
        public let month: String
    }

    public let fileAccounts: [String]
    public let account: ImportAccount.Mapped
    public let rows: Int
    public let heldRows: Int
    public let months: [Month]
    public let cutoff: LedgerDay

    public var id: String { account.path }

    enum CodingKeys: String, CodingKey {
        case account, rows, months, cutoff
        case fileAccounts = "file_accounts"
        case heldRows = "held_rows"
    }
}

/// The investment half of a Quicken file.
public struct ImportInvestments: Decodable, Hashable, Sendable {
    public struct Account: Decodable, Hashable, Sendable, Identifiable {
        public let fileAccount: String
        public let quickenType: String
        public let closed: Bool
        public let closedOn: String?
        public let securities: Int
        public let shareChanges: Int
        public let cashLines: Int
        public let suggestedPath: String?
        /// What the import would do with it; nil while it is left out.
        public let plan: Plan?

        public var id: String { fileAccount }
        var hasHistory: Bool { shareChanges > 0 || cashLines > 0 }

        enum CodingKeys: String, CodingKey {
            case closed, securities, plan
            case fileAccount = "file_account"
            case quickenType = "quicken_type"
            case closedOn = "closed_on"
            case shareChanges = "share_changes"
            case cashLines = "cash_lines"
            case suggestedPath = "suggested_path"
        }
    }

    public struct Plan: Decodable, Hashable, Sendable {
        public struct Created: Decodable, Hashable, Sendable {
            public let name: String
        }

        public struct Conflict: Decodable, Hashable, Sendable {
            public let security: String
            public let reason: String
            public let detail: String
        }

        public struct CutoffNote: Decodable, Hashable, Sendable {
            public let symbol: String
            public let note: String
            public let detail: String
        }

        public let willCreate: Created?
        public let cutoff: LedgerDay?
        public let needsSymbol: [String]
        public let conflicts: [Conflict]
        public let cutoffNotes: [CutoffNote]?

        enum CodingKeys: String, CodingKey {
            case cutoff, conflicts
            case willCreate = "will_create"
            case needsSymbol = "needs_symbol"
            case cutoffNotes = "cutoff_notes"
        }
    }

    public struct Security: Decodable, Hashable, Sendable, Identifiable {
        public let security: String
        public let needsSymbol: Bool
        public var id: String { security }

        enum CodingKeys: String, CodingKey {
            case security
            case needsSymbol = "needs_symbol"
        }
    }

    /// A split Quicken downloaded and nobody entered.
    public struct Split: Decodable, Hashable, Sendable {
        public let fileAccount: String
        public let security: String
        public let symbol: String?
        public let on: LedgerDay
        public let ratio: String

        enum CodingKeys: String, CodingKey {
            case security, symbol, on, ratio
            case fileAccount = "file_account"
        }
    }

    public let accounts: [Account]
    public let securities: [Security]
    public let downloadedSplits: [Split]
    /// The request creates an account whose holdings are entered by hand.
    public let requiresAdmin: Bool

    enum CodingKeys: String, CodingKey {
        case accounts, securities
        case downloadedSplits = "downloaded_splits"
        case requiresAdmin = "requires_admin"
    }
}

extension ImportPreview {
    /// The accounts of the Accounts step. A Quicken file's investment accounts have their own.
    public var registerAccounts: [ImportAccount] { accounts.filter { !$0.isInvestment } }

    /// The accounts of the Investments step: those with a history.
    public var investmentAccounts: [ImportInvestments.Account] {
        investments?.accounts.filter(\.hasHistory) ?? []
    }

    public func account(_ name: String) -> ImportAccount? { accounts.first { $0.name == name } }

    /// One count over all accounts.
    public func total(_ count: KeyPath<ImportCounts, Int>) -> Int {
        accounts.reduce(0) { $0 + $1.counts[keyPath: count] }
    }

    /// The commit would write something.
    public var hasAnythingToDo: Bool { newTransactions > 0 || total(\.promoted) > 0 }

    /// Every row of the file is already in Purser.
    public var isNothingNew: Bool { !hasAnythingToDo && total(\.skippedDedup) > 0 }
}
