import Foundation

@testable import PurserKit

/// What the Account menu's tests share.
enum OptionSamples {
    static let today = LedgerDay("2026-12-26")!
    static let values = Values(
        locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "America/New_York")!)

    static func account(_ type: String, _ more: [String: JSONValue] = [:]) throws
        -> AccountSettings
    {
        var body: [String: JSONValue] = [
            "id": "a", "name": "Everyday", "path": "assets.everyday", "type": .string(type),
            "currency": "USD", "balance": "125.5000",
        ]
        body.merge(more) { $1 }
        return try JSONValue.object(body).decode(AccountSettings.self)
    }

    @MainActor static func writer(_ backend: any PurserBackend, _ account: String = "a")
        -> AccountWriter
    {
        AccountWriter(
            account: account, client: PurserClient(backend),
            reads: Reads(backend: backend, socket: nil))
    }
}
