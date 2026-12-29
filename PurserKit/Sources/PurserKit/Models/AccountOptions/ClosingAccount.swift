import PurserAPI

/// What closing an account does to the balance it still has.
public struct ClosingAccount: Sendable {
    public static let usualCategory = "expenses.adjustments"

    public let account: AccountSettings
    /// What a final balancing transaction can be booked to: categories without one beneath them.
    public let categories: CategoryList

    public init(_ account: AccountSettings, categories: [Components.Schemas.AccountOut]) {
        self.account = account
        let parents = Set(
            categories.map { $0.path.split(separator: ".").dropLast().joined(separator: ".") })
        self.categories = CategoryList(
            categories: categories.filter { !parents.contains($0.path) }, accounts: [],
            account: nil, offer: .init(transfers: false))
    }

    var balance: Money { account.postingsBalance ?? account.balance ?? .zero }

    /// A loan and an asset close at zero through a change of their value instead.
    private var isValued: Bool { ["property", "loan"].contains(account.type) }

    public var needsCategory: Bool { !balance.isZero && !isValued }

    /// The usual category is made when it is not there yet.
    public var makesUsualCategory: Bool {
        !categories.choices.contains { $0.value == Self.usualCategory }
    }

    public func balanceWords(_ values: Values) -> String {
        values.money(balance, currency: account.currency)
    }

    /// What the server will post, before the person closes it.
    public func consequence(_ values: Values) -> String? {
        if balance.isZero { return nil }
        switch account.type {
        case "loan":
            return "Closing today posts this as a change in its balance, so the loan closes at "
                + "zero."
        case "property":
            return "Closing today posts this as a change in value, so the asset closes at zero. "
                + "To close on a sale date, use Sell or Dispose… instead."
        default:
            let amount = values.money(balance.negated, currency: account.currency)
            return "Purser will post a final balancing transaction of \(amount) to this category."
        }
    }
}
