import Foundation

@testable import PurserKit

enum Samples {
    static let values = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)
    static let now = Date(timeIntervalSince1970: 1_797_249_600)  // Dec 14, 2026, 12:00 UTC

    static func account(
        _ id: String, _ name: String, _ type: String, _ balance: String?,
        currency: String = "USD", group: String? = nil, favorite: Bool = false,
        connection: String? = nil, kind: String? = nil, provider: String? = nil,
        hidden: Bool = false, closed: Bool = false
    ) -> ListedAccount {
        ListedAccount(
            AccountSummary(
                id: id, name: name, type: type, balance: balance.flatMap(Money.init),
                currency: currency, investmentGroup: group, isFavorite: favorite,
                connection: connection),
            path: "path.\(id)", assetKind: kind, provider: provider, isHidden: hidden,
            isClosed: closed)
    }

    static let mixed = [
        account("a-loan", "Mortgage", "loan", "-250000.0000"),
        account("a-chk", "Checking", "checking", "1200.5000"),
        account("a-brk", "Brokerage", "brokerage", "5000.0000"),
        account("a-sav", "Savings", "savings", "800.2500"),
        account("a-car", "Family Car", "property", "18000.0000", kind: "car"),
        account("a-cc", "Card", "credit_card", "-99.9900"),
        account("a-x", "Mystery", "crypto_wallet", "1.0000"),
    ]
}
