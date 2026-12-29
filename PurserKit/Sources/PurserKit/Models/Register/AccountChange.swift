/// What changed about an account a moment ago, as its page says it for as long as a row glows.
public struct AccountChange: Hashable, Sendable {
    /// `Purser Agent · was Old Name, hidden`, beside the facts under the page's title.
    public let title: String?
    /// `Purser Agent · was $950.00`, beside the balance.
    public let balance: String?

    init(
        _ glow: Glow<RegisterAccount>, now account: RegisterAccount, _ values: Values,
        today: LedgerDay?
    ) {
        title = glow.words { old in
            replaced(
                (old.name, account.name), (Self.hidden(old), Self.hidden(account)),
                (Self.closed(old), Self.closed(account)))
        }
        let isSame =
            glow.previous.map {
                Self.balance($0, values, today) == Self.balance(account, values, today)
            } ?? true
        balance = isSame ? nil : glow.words { [Self.balance($0, values, today)] }
    }

    private static func hidden(_ account: RegisterAccount) -> String? {
        account.isHidden ? "hidden" : nil
    }

    private static func closed(_ account: RegisterAccount) -> String? {
        account.isClosed ? "closed" : nil
    }

    private static func balance(
        _ account: RegisterAccount, _ values: Values, _ today: LedgerDay?
    ) -> String {
        BalanceSummary(account, values: values, today: today).balance
    }

    /// Whether the page's title or its balance says something else.
    static func differs(
        _ old: RegisterAccount, _ new: RegisterAccount, _ values: Values, today: LedgerDay?
    ) -> Bool {
        old.name != new.name || old.isHidden != new.isHidden || old.isClosed != new.isClosed
            || balance(old, values, today) != balance(new, values, today)
    }
}
