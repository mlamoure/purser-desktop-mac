import Foundation
import PurserAPI

@testable import PurserKit

/// Made-up answers in the server's shape, for the tests of Bills & income.
enum BillsSamples {
    static let today = LedgerDay("2026-12-14")!
    static let values = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)
    static let names = PathNames([(path: "expenses.housing.rent", name: "Rent")])

    static let checking = account("a", "Everyday Checking", "assets.checking", "checking")
    static let card = account("c", "Rewards Card", "liabilities.card", "credit_card")
    static let accounts = [checking, card]

    static func account(
        _ id: String, _ name: String, _ path: String, _ type: String, virtual: Bool = false,
        closed: Bool = false
    ) -> Components.Schemas.AccountOut {
        let text = """
            {"id": "\(id)", "parent_id": null, "name": "\(name)", "type": "\(type)",
             "is_virtual": \(virtual), "path": "\(path)", "description": null, "currency": "USD",
             "external_id": null, "connection_id": null, "min_balance": null,
             "credit_limit": null, "hidden_at": null, "favorite_at": null,
             "closed_at": \(closed ? "\"2026-01-01T00:00:00Z\"" : "null"),
             "created_at": "2025-01-01T00:00:00Z"}
            """
        return decode(text)
    }

    /// Rent of $1,500 from checking on the 1st, with `fields` replaced or added.
    static func schedule(_ fields: [String: JSONValue] = [:]) -> Schedule {
        let rent: [String: JSONValue] = [
            "id": "s1", "account_id": "a", "amount": "-1500.0000", "amount_match": "exact",
            "amount_type": "fixed", "autopost_policy": "auto_post", "currency": "USD",
            "dtstart": "2026-01-01", "ended_at": nil, "estimate_basis": nil, "name": "The flat",
            "memo": "The flat", "next_due": "2027-01-01", "rrule": "FREQ=MONTHLY;BYMONTHDAY=1",
            "source": "user", "status": "active", "payee": "Example Property Co",
            "category_path": "expenses.housing.rent",
        ]
        return decode(.object(rent.merging(fields) { $1 }))
    }

    static func occurrence(_ fields: [String: JSONValue] = [:]) -> Occurrence {
        let rent: [String: JSONValue] = [
            "transaction_id": "t1", "status": "expected", "date": "2026-12-18",
            "occurrence_date": "2026-12-18", "amount": "-95.0000", "pinned": false,
            "overdue": false, "basis": "fixed",
        ]
        return decode(.object(rent.merging(fields) { $1 }))
    }

    static func decode<T: Decodable>(_ value: JSONValue) -> T {
        try! Coding.decoder.decode(T.self, from: Coding.encoder.encode(value))
    }

    private static func decode<T: Decodable>(_ text: String) -> T {
        try! Coding.decoder.decode(T.self, from: Data(text.utf8))
    }
}

extension APIRequest {
    /// The JSON it sends.
    var sent: JSONValue {
        if case .json(let value) = body { value } else { .null }
    }
}
