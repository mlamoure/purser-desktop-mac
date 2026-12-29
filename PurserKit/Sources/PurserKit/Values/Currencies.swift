import PurserAPI

/// Which currency an amount is in when the server's answer does not say: that of its account.
public struct Currencies: Hashable, Sendable {
    /// By the account's identifier, its path or its name in a file.
    private var known: [String: String] = [:]
    private var all: Set<String> = []

    init() {}

    init(_ accounts: [Components.Schemas.AccountOut]) {
        for account in accounts where !account.isVirtual {
            add(account.currency, for: [account.id, account.path])
        }
    }

    mutating func add(_ currency: String, for keys: [String]) {
        for key in keys { known[key] = currency }
        all.insert(currency)
    }

    subscript(key: String?) -> String? { key.flatMap { known[$0] } }

    /// The currency of all these accounts, or of every account when none is named. Not known when
    /// they differ: a sign that may be wrong is worse than none.
    func shared(by keys: [String] = []) -> String {
        let found = keys.isEmpty ? all : Set(keys.map { known[$0] ?? Values.unknownCurrency })
        return found.count == 1 ? found.first! : Values.unknownCurrency
    }
}
