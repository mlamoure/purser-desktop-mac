import Foundation

extension Route {
    /// Transactions with these filters. Without any it is the page itself.
    public static func transactions(matching filters: TransactionFilters) -> Route {
        filters == TransactionFilters() ? .transactions : .transactionsMatching(filters)
    }

    /// The transactions of every account that a search finds.
    public static func transactionsSearch(_ text: String) -> Route {
        .transactions(matching: TransactionFilters(rows: RegisterFilters(search: text)))
    }
}
