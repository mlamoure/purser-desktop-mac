import Foundation
import PurserAPI

@testable import PurserKit

let american = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)

/// A part of the API as the server would send it: a whole object of its kind with some members
/// replaced, so that a test names only what it is about.
func answer<T: Decodable>(_ base: JSONValue, _ changes: [String: JSONValue]) throws -> T {
    let value = base.with(changes)
    return try Coding.decoder.decode(T.self, from: Coding.encoder.encode(value))
}

func recorded(_ fixture: String) throws -> JSONValue {
    try Coding.decoder.decode(JSONValue.self, from: SyntheticBackend.fixture(fixture))
}

/// One transaction, from the recorded list's first with no schedule.
func transaction(
    _ changes: [String: JSONValue]
) throws -> Components.Schemas.TransactionOut {
    let rows = try recorded("Overview/recent")["items"]?.elements ?? []
    return try answer(rows[1], changes)
}
