import Foundation

/// The transaction a link names, as `GET /transactions/{id}` sends it: which account it is on now,
/// and what is needed to find its row.
struct LinkedTransaction: Decodable, Sendable {
    struct Posting: Decodable, Sendable {
        let accountID: String
        let accountPath: String

        enum CodingKeys: String, CodingKey {
            case accountID = "account_id"
            case accountPath = "account_path"
        }
    }

    /// Of the row as it is now: a saved link may name an older revision.
    let id: String
    let date: LedgerDay
    let accountPath: String?
    let isVoided: Bool
    let postings: [Posting]

    enum CodingKeys: String, CodingKey {
        case id, date, postings, status, void
        case accountPath = "account_path"
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        date = try values.decode(LedgerDay.self, forKey: .date)
        accountPath = try values.decodeIfPresent(String.self, forKey: .accountPath)
        let hasVoid = try values.contains(.void) && !values.decodeNil(forKey: .void)
        isVoided = try hasVoid || values.decode(String.self, forKey: .status) == "void"
        postings = try values.decodeIfPresent([Posting].self, forKey: .postings) ?? []
    }

    func isOn(_ account: String) -> Bool { postings.contains { $0.accountID == account } }

    /// The account the row itself is on, when that is not the one asked about.
    var home: String? {
        (postings.first { $0.accountPath == accountPath } ?? postings.first)?.accountID
    }
}

/// Finds one transaction in a register that holds only the pages in view.
///
/// The usual order lists the newest day first. So the rows dated after the transaction's day come
/// before that day's, and its place among them is its place in the day.
struct RegisterPlace: Sendable {
    let filters: RegisterFilters
    let index: Int

    /// Where the row is, in the first view that lists it. Nil when none does.
    static func find(
        _ row: LinkedTransaction, account: String, today: LedgerDay?, client: PurserClient
    ) async throws -> RegisterPlace? {
        // Plans are in Upcoming alone, and what has happened is in All Activity.
        let isAhead = today.map { row.date > $0 } ?? false
        for view in isAhead ? [RegisterView.upcoming, .all] : [.all, .upcoming] {
            var filters = RegisterFilters(view: view, showsVoided: row.isVoided)
            let day = DayRange(start: row.date, end: row.date)
            var onDay = filters
            onDay.dates = day
            let rows = try await client.get(
                .get(
                    "/transactions",
                    query: onDay.query(account: account, today: today) + [("limit", "200")]),
                as: RegisterPage.self)
            guard let inDay = rows.items.firstIndex(where: { $0.id == row.id }) else {
                // A day with more rows than one answer holds is shown alone.
                guard rows.nextCursor != nil else { continue }
                filters.dates = day
                return RegisterPlace(filters: filters, index: 0)
            }
            let newer = try await client.get(
                newerRows(than: row.date, filters: filters, account: account, today: today),
                as: RegisterPage.self)
            return RegisterPlace(filters: filters, index: (newer.total ?? 0) + inDay)
        }
        return nil
    }

    /// The read of the row itself.
    static func row(_ id: String, account: String) -> APIRequest {
        .get("/transactions/\(id)", query: [("account", account)])
    }

    /// The read whose `total` is the number of rows listed before `day`'s first.
    static func newerRows(
        than day: LedgerDay, filters: RegisterFilters, account: String, today: LedgerDay?
    ) -> APIRequest {
        var filters = filters
        let next = day.adding(days: 1)
        filters.dates.start = filters.dates.start.map { max($0, next) } ?? next
        return .get(
            "/transactions", query: filters.query(account: account, today: today) + [("limit", "1")]
        )
    }
}
