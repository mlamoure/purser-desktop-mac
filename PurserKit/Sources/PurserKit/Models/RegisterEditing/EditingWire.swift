import Foundation

// What the server answers about a register's rows while they are edited. Amounts stay `Money`.

/// A split the server recommends for a row, with where its lines come from.
public struct RecommendedSplit: Decodable, Hashable, Sendable {
    public struct Line: Decodable, Hashable, Sendable {
        /// A category's path, or `[account path]`.
        public let target: String
        public let amount: Money
    }

    /// The suggestion that is decided.
    public let id: String
    public let lines: [Line]
    let copiedFromDate: LedgerDay?
    let copiedFromAmount: Money?
    let payee: String?
    let schedule: String?

    enum CodingKeys: String, CodingKey {
        case id, lines, payee, schedule
        case copiedFromDate = "copied_from_date"
        case copiedFromAmount = "copied_from_amount"
    }
}

/// Two rows on two accounts that may be one transfer.
public struct TransferPair: Decodable, Hashable, Sendable, Identifiable {
    public let outgoingID: String
    public let incomingID: String
    /// Without a sign.
    let amount: Money
    let daysApart: Int
    let outgoingAccount: String?
    let incomingAccount: String?
    let outgoingDate: LedgerDay?
    let incomingDate: LedgerDay?
    let outgoingText: String?
    let incomingText: String?
    /// The open card about it, when there is one.
    let suggestionID: String?

    public var id: String { "\(outgoingID):\(incomingID)" }

    enum CodingKeys: String, CodingKey {
        case amount
        case outgoingID = "outgoing_id"
        case incomingID = "incoming_id"
        case daysApart = "date_gap_days"
        case outgoingAccount = "outgoing_account_name"
        case incomingAccount = "incoming_account_name"
        case outgoingDate = "outgoing_date"
        case incomingDate = "incoming_date"
        case outgoingText = "outgoing_description"
        case incomingText = "incoming_description"
        case suggestionID = "suggestion_id"
    }

    func has(_ id: String) -> Bool { outgoingID == id || incomingID == id }
}

/// A new row as the server saved it, and the rows elsewhere that may be its other side.
struct SavedTransaction: Decodable, Sendable {
    struct Candidate: Decodable, Sendable {
        let outgoingID: String
        let incomingID: String
        let accountName: String?
        let date: LedgerDay?
        let daysApart: Int

        enum CodingKeys: String, CodingKey {
            case date
            case outgoingID = "outgoing_id"
            case incomingID = "incoming_id"
            case accountName = "account_name"
            case daysApart = "days_apart"
        }
    }

    let id: String
    let date: LedgerDay
    let status: String
    let amount: Money?
    let description: String?
    let categoryPath: String?
    /// The rule that marking a securities trade proposed.
    let suggestionID: String?
    let transferCandidates: [Candidate]?

    /// Its recommended transfers, before the matching gives the row a card.
    func pairs(account name: String) -> [TransferPair] {
        (transferCandidates ?? []).compactMap { found in
            guard let amount else { return nil }
            let isIncoming = found.incomingID == id
            return TransferPair(
                outgoingID: found.outgoingID, incomingID: found.incomingID,
                amount: amount.isNegative ? amount.negated : amount, daysApart: found.daysApart,
                outgoingAccount: isIncoming ? found.accountName : name,
                incomingAccount: isIncoming ? name : found.accountName,
                outgoingDate: isIncoming ? found.date : date,
                incomingDate: isIncoming ? date : found.date,
                outgoingText: isIncoming ? nil : description,
                incomingText: isIncoming ? description : nil, suggestionID: nil)
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, date, status, amount, description
        case categoryPath = "category_path"
        case suggestionID = "suggestion_id"
        case transferCandidates = "transfer_candidates"
    }
}

/// What an edit of a posted row would do, before it is saved.
public struct EditPreview: Decodable, Hashable, Sendable {
    struct Posting: Decodable, Hashable, Sendable {
        let account: String
        let amount: Money
        let currency: String
    }

    struct Entry: Decodable, Hashable, Sendable {
        let transactionID: String
        let date: LedgerDay?
        let description: String?
        let payee: String?
        let postings: [Posting]

        enum CodingKeys: String, CodingKey {
            case date, description, payee, postings
            case transactionID = "transaction_id"
        }
    }

    struct Removal: Decodable, Hashable, Sendable {
        let id: String
        let kind: String
        let transactionIDs: [String]

        enum CodingKeys: String, CodingKey {
            case id, kind
            case transactionIDs = "transaction_ids"
        }
    }

    let previewToken: String
    let removeMatches: [Removal]
    let affected: [Entry]
    let deltas: [Posting]

    enum CodingKeys: String, CodingKey {
        case affected, deltas
        case previewToken = "preview_token"
        case removeMatches = "remove_matches"
    }
}

struct EditResult: Decodable, Sendable {
    let editID: String
    /// The row that took the edited one's place.
    let transactionID: String

    enum CodingKeys: String, CodingKey {
        case editID = "edit_id"
        case transactionID = "transaction_id"
    }
}

/// The rows of an account that could be a transfer's other side, nearest first.
public struct TransferPartners: Decodable, Hashable, Sendable {
    public struct Row: Decodable, Hashable, Sendable, Identifiable {
        public let id: String
        let date: LedgerDay
        let payee: String?
        let description: String?
        let amount: Money
        let daysApart: Int

        enum CodingKeys: String, CodingKey {
            case id, date, payee, description, amount
            case daysApart = "days_apart"
        }
    }

    public let rows: [Row]
}

/// A split as it is saved, from the row's own read.
struct SavedSplit: Decodable, Sendable {
    struct Line: Decodable, Hashable, Sendable {
        struct Automatic: Decodable, Hashable, Sendable {
            let suggestionID: String
            let at: String

            enum CodingKeys: String, CodingKey {
                case at
                case suggestionID = "suggestion_id"
            }
        }

        let target: String
        let amount: Money
        let memo: String?
        let backingIDs: [String]?
        let unbacked: Bool?
        let backedAutomatically: Automatic?
        let mergeID: String?
        /// `feed_rows` or `kept`.
        let mergeKind: String?
        let suggestionID: String?
        let takesDifference: Bool?

        enum CodingKeys: String, CodingKey {
            case target, amount, memo, unbacked
            case backingIDs = "backing_ids"
            case backedAutomatically = "backed_automatically"
            case mergeID = "merge_id"
            case mergeKind = "merge_kind"
            case suggestionID = "suggestion_id"
            case takesDifference = "takes_difference"
        }
    }

    struct Split: Decodable, Sendable {
        let accountPath: String
        let lines: [Line]

        enum CodingKeys: String, CodingKey {
            case lines
            case accountPath = "account_path"
        }
    }

    let amount: Money?
    let split: Split?
}

/// A bank row that could settle a split's account line.
public struct BackingRow: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    let date: LedgerDay
    let amount: Money
    let payee: String?
    let description: String?
    let status: String
    /// It settles this split already.
    let backing: Bool
}

struct BackingRows: Decodable, Sendable { let candidates: [BackingRow] }

/// A name the server completes a payee with.
public struct PayeeChoice: Decodable, Hashable, Sendable, Identifiable {
    public let payee: String
    /// What it usually takes in the account that was asked about.
    public let category: String?
    public let count: Int
    public let lastUsed: LedgerDay?

    public var id: String { payee }

    enum CodingKeys: String, CodingKey {
        case payee, category, count
        case lastUsed = "last_used"
    }
}

struct PayeeChoices: Decodable, Sendable { let items: [PayeeChoice] }
