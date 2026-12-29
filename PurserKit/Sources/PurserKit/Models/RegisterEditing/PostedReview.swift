import Foundation

/// An edit of a posted row that waits for the person's word: what it would change, and the one
/// call that makes it.
public struct PostedReview: Hashable, Sendable {
    /// A match that the edit takes apart, with the rows in it.
    public struct Removal: Hashable, Sendable, Identifiable {
        public struct Entry: Hashable, Sendable {
            public let title: String
            /// `Everyday Checking -$45.00`
            public let postings: [String]
        }

        public let id: String
        /// `Transfer match`
        public let title: String
        public let entries: [Entry]
    }

    /// What an account's balance changes by.
    public struct Change: Hashable, Sendable {
        public let account: String
        public let amount: String
        public let spoken: String
    }

    public let removals: [Removal]
    public let changes: [Change]

    let id: String
    let body: [String: JSONValue]
    let token: String
    /// Made once, so that however often the button is pressed the edit is made once.
    let retryKey: String
    /// Saved after the edit, on the row that takes the old one's place.
    let memo: String?

    public var action: String {
        removals.isEmpty ? "Save Edit" : "Remove Match and Save Edit"
    }

    public static let warning = "Saving this edit will remove the following matches."
    public static let heading = "Account balance changes"
    public static let noChanges = "Balances stay the same."

    init(
        _ preview: EditPreview, of id: String, body: [String: JSONValue], memo: String?,
        in context: RegisterContext
    ) {
        self.id = id
        self.body = body
        self.memo = memo
        token = preview.previewToken
        retryKey = UUID().uuidString.lowercased()
        let values = context.values
        func written(_ posting: EditPreview.Posting, _ sign: Values.SignStyle) -> String {
            values.money(
                posting.amount, currency: posting.currency, sign: sign,
                places: posting.amount.placesShown)
        }
        removals = preview.removeMatches.map { match in
            let kind = match.kind.replacing("_", with: " ")
            return Removal(
                id: match.id, title: kind.prefix(1).uppercased() + kind.dropFirst(),
                entries: match.transactionIDs.map { id in
                    guard let row = preview.affected.first(where: { $0.transactionID == id })
                    else { return Removal.Entry(title: "Another transaction", postings: []) }
                    let name = row.description?.nonblank ?? row.payee?.nonblank ?? Values.missing
                    return Removal.Entry(
                        title: "\(context.day(row.date)) · \(name)",
                        postings: row.postings.map {
                            "\(context.names.name($0.account)) \(written($0, .automatic))"
                        })
                })
        }
        changes = preview.deltas.map { delta in
            Change(
                account: context.names.name(delta.account), amount: written(delta, .always),
                spoken: values.spokenMoney(delta.amount, currency: delta.currency, sign: .always))
        }
    }

    var request: APIRequest {
        RegisterWrites.applyEdit(
            id, body, token: token, retryKey: retryKey, removesMatches: !removals.isEmpty)
    }
}

/// The row changed on the server after it was read here: nothing was saved.
public struct StaleEdit: LocalizedError {
    public let sentence: String
    public var errorDescription: String? { sentence }
    /// The row it is now, where that was read.
    public private(set) var now: RowState?

    init(sentence: String) { self.sentence = sentence }

    /// `hasSaved`: a part of the edit went through before.
    init(_ now: RowState?, hasSaved: Bool = false) {
        self.now = now
        sentence =
            (now?.status == "posted"
                ? "It is posted now." : "It is no longer the transaction that was open here.")
            + (hasSaved ? " Nothing more was saved." : " Nothing was saved.")
    }
}

/// Which row an id names now, and how far it got: a bank row takes the place of the one it matches.
public struct RowState: Decodable, Hashable, Sendable {
    public let id: String
    public let date: LedgerDay
    let status: String
}

/// The edit was made and the memo was not.
public struct MemoNotSaved: LocalizedError {
    let reason: String
    /// The edit that was made.
    public let edit: EditNotice?
    public var errorDescription: String? {
        "The edit was saved, but the memo was not. \(reason)"
    }
}

extension Money {
    /// A correction smaller than a cent shows all of itself.
    fileprivate var placesShown: Int? {
        let parts = string.split(separator: ".")
        guard parts.count == 2 else { return nil }
        let places = parts[1].count - parts[1].reversed().prefix { $0 == "0" }.count
        return places > 2 ? places : nil
    }
}
