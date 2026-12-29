import Foundation

@testable import PurserKit

/// A row as the server sends it, with some members replaced.
func sampleRow(_ changes: [String: JSONValue] = [:]) throws -> RegisterTransaction {
    let row: JSONValue = [
        "id": "t1", "date": "2026-12-10", "payee": "Contoso Coffee", "description": nil,
        "memo": nil, "status": "posted", "origin": "import", "amount": "-4.5000",
        "balance": "1200.0000", "account_path": "assets.checking",
        "category_path": "expenses.dining", "transfer_account_path": nil, "is_transfer": false,
        "needs_review": false, "clearing_status": "cleared", "clearing_date": "2026-12-11",
        "created_at": "2026-12-10T10:00:00Z",
    ]
    return try Coding.decoder.decode(
        RegisterTransaction.self, from: Coding.encoder.encode(row.with(changes)))
}

func sampleContext(hasFeed: Bool = true) -> RegisterContext {
    RegisterContext(
        accountPath: "assets.checking", currency: "USD", hasFeed: hasFeed,
        names: PathNames([
            (path: "expenses.dining", name: "Dining"),
            (path: "assets.savings", name: "Rainy Day Savings"),
            (path: "assets.checking", name: "Everyday Checking"),
            (path: "income.salary", name: "Salary & wages"),
            (path: "expenses.taxes", name: "Taxes"),
        ]), values: sampleValues, today: LedgerDay("2026-12-13"))
}

let sampleValues = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)

func words(_ changes: [String: JSONValue] = [:], hasFeed: Bool = true) throws -> RegisterRowWords {
    RegisterRowWords(try sampleRow(changes), in: sampleContext(hasFeed: hasFeed))
}

/// An account as the server sends it.
func sampleAccount(
    _ type: String, _ changes: [String: JSONValue] = [:]
) throws -> RegisterAccount {
    let account: JSONValue = [
        "id": "a1", "name": "Everyday Checking", "path": "assets.checking", "type": .string(type),
        "currency": "USD", "balance": "950.0000", "feed_provider": "simplefin",
    ]
    return try Coding.decoder.decode(
        RegisterAccount.self, from: Coding.encoder.encode(account.with(changes)))
}

func sampleFigures(
    difference: String?, notCleared: Int = 0, total: String = "0", unexplained: String = "0",
    _ changes: [String: JSONValue] = [:]
) -> JSONValue {
    let figures: JSONValue = [
        "purser_balance": "950.0000", "cleared_balance": "1000.0000",
        "pending_at_bank_count": 0, "pending_at_bank_total": "0",
        "uncleared_count": .number(Decimal(notCleared)), "uncleared_total": .string(total),
        "not_cleared_count": .number(Decimal(notCleared)), "not_cleared_total": .string(total),
        "difference": difference.map { .string($0) } ?? nil,
        "unexplained_difference": .string(unexplained),
    ]
    return figures.with(changes)
}

/// A server that pages a register of `count` rows as the real one does: a cursor in the usual
/// order, an offset in any.
struct PagedRegister: Sendable {
    var count: Int
    var renamed: [Int: String] = [:]

    func answer(_ request: APIRequest) throws -> APIAnswer {
        func value(_ name: String) -> String? { request.query.first { $0.name == name }?.value }
        let isUsual = value("sort") == nil
        let after = value("after").flatMap { Int($0.dropFirst(1)) }
        if after != nil, !isUsual { return APIAnswer(status: 422, body: Data("{}".utf8)) }
        let offset = after ?? value("offset").flatMap { Int($0) } ?? 0
        let limit = value("limit").flatMap { Int($0) } ?? 50
        let places = offset..<max(offset, min(count, offset + limit))
        let items: [JSONValue] = places.map { place in
            [
                "id": .string("t\(place)"), "date": "2026-12-10", "status": "posted",
                "origin": "import", "payee": .string(renamed[place] ?? "Payee \(place)"),
                "amount": "-1.0000", "is_transfer": false, "needs_review": false,
            ]
        }
        let next: JSONValue =
            isUsual && places.upperBound < count ? .string("c\(places.upperBound)") : nil
        let body: JSONValue = [
            "items": .array(items), "total": after == nil ? .number(Decimal(count)) : nil,
            "limit": .number(Decimal(limit)), "offset": .number(Decimal(offset)),
            "next_cursor": next,
        ]
        return APIAnswer(status: 200, body: try Coding.encoder.encode(body))
    }
}
