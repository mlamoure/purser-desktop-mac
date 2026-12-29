import Foundation

/// Where a window can go. What is written to disk of it is `restorable`.
public enum Route: Hashable, Codable, Sendable {
    case overview, attention, transactions, spending, bills, budgets, investments, accounts
    /// An account's page, with one of its transactions selected or none.
    case account(String, transaction: String?)
    case holding(account: String, symbol: String)
    /// Needs attention with one type's first item open, or one item by any id the server knows it
    /// by: a suggestion's, a transaction's.
    case attentionItem(type: String, item: String?)
    /// An account's register listing what the filters say, and its chart with a forecast of so many
    /// days: 0 for none, nil for what the account opens with.
    case register(String, RegisterFilters, forecast: Int? = nil)
    /// Transactions with these filters: a search's, a payee's, a figure's of Spending.
    case transactionsMatching(TransactionFilters)
    /// Spending with this period, category and accounts.
    case spendingMatching(SpendingQuery)
    /// The rows somebody chose to show, with their note.
    case selection(TransactionSelection)
    /// Bills & income with this schedule selected, or its occurrence of an ISO day.
    case schedule(String, occurrence: String?)
    /// Bills & income with this schedule's form open.
    case editSchedule(String)
    /// Budgets with a budget and a period on screen.
    case budget(BudgetLink)

    /// The pages in the sidebar's order, which is also that of ⌘1 to ⌘8.
    public static let pages: [Route] = [
        .overview, .attention, .transactions, .spending, .bills, .budgets, .investments, .accounts,
    ]

    /// What page this is, whatever it shows.
    public enum Kind: String, CaseIterable, Sendable {
        case overview, attention, transactions, spending, bills, budgets, investments, accounts
        case account, holding, selection
    }

    public var kind: Kind {
        switch self {
        case .overview: .overview
        case .attention, .attentionItem: .attention
        case .transactions, .transactionsMatching: .transactions
        case .selection: .selection
        case .spending, .spendingMatching: .spending
        case .bills, .schedule, .editSchedule: .bills
        case .budgets, .budget: .budgets
        case .investments: .investments
        case .accounts: .accounts
        case .account, .register: .account
        case .holding: .holding
        }
    }

    /// The page's name. An account's page goes by the account's own name once that is read.
    public var title: String {
        switch self {
        case .overview: "Overview"
        case .attention, .attentionItem: "Needs attention"
        case .transactions, .transactionsMatching: "Transactions"
        case .selection: "Selected transactions"
        case .spending, .spendingMatching: "Spending"
        case .bills, .schedule, .editSchedule: "Bills & income"
        case .budgets, .budget: "Budgets"
        case .investments: "Investments"
        case .accounts: "Accounts"
        case .account, .register: "Account"
        case .holding(_, let symbol): symbol
        }
    }

    /// The route whose row the sidebar selects while this one is shown.
    public var sidebarRoute: Route {
        switch self {
        case .account(let id, _), .register(let id, _, _): .account(id, transaction: nil)
        case .holding: .investments
        case .attentionItem: .attention
        case .transactionsMatching, .selection: .transactions
        case .spendingMatching: .spending
        case .schedule, .editSchedule: .bills
        case .budget: .budgets
        default: self
        }
    }

    /// The account whose page this is.
    public var account: String? {
        switch self {
        case .account(let id, _), .register(let id, _, _): id
        default: nil
        }
    }

    /// What the search field holds when the page opens.
    public var search: String {
        switch self {
        case .register(_, let filters, _): filters.search
        case .transactionsMatching(let filters): filters.rows.search
        default: ""
        }
    }

    /// The route as it may be written to disk: ids and choices, without a searched text or dates,
    /// which say what a person looked for.
    public var restorable: Route {
        switch self {
        case .register(let id, var filters, let forecast):
            filters.search = ""
            filters.dates = DayRange()
            return .register(id, filters, forecast: forecast)
        case .transactionsMatching(var filters):
            filters.rows.search = ""
            filters.rows.dates = DayRange()
            filters.payee = nil
            return .transactions(matching: filters)
        // The page keeps what it shows with its own state.
        case .spendingMatching: return .spending
        case .selection(let selection): return .selection(TransactionSelection(ids: selection.ids))
        default: return self
        }
    }
}

/// The page `PURSER_START` names: a page's kind, `account:Everyday Checking`, with a transaction's
/// id after another colon to select that row, `holding:Index Brokerage:VTI`, or
/// `attention:payment_variations`, with an item's id after another colon or not, or
/// `selection:` with transactions' ids between commas. An account goes by its name, because its id
/// differs in every synthetic household.
public enum StartPage: Hashable, Sendable {
    case page(Route)
    case account(named: String, transaction: String? = nil)
    case holding(accountNamed: String, symbol: String)

    /// Nil for a name that is no page.
    public init?(_ name: String) {
        let parts = name.split(separator: ":", maxSplits: 2).map(String.init)
        switch (parts.first, parts.count) {
        case ("account", 2): self = .account(named: parts[1])
        case ("account", 3): self = .account(named: parts[1], transaction: parts[2])
        case ("holding", 3): self = .holding(accountNamed: parts[1], symbol: parts[2])
        case ("attention", 2...):
            self = .page(.attentionItem(type: parts[1], item: parts.dropFirst(2).first))
        case ("selection", 2):
            let ids = parts[1].split(separator: ",").map(String.init)
            self = .page(.selection(TransactionSelection(ids: ids)))
        default:
            // It may have what the web's address of the page can say after it: "bills?edit=…".
            let page = name.prefix { $0 != "?" }
            guard let known = Route.pages.first(where: { $0.kind.rawValue == page }),
                let route = Route(webPath: known.webPage + name.dropFirst(page.count))
            else { return nil }
            self = .page(route)
        }
    }

    /// Nil while the account it names is not among `accounts`.
    public func route(among accounts: [AccountSummary]) -> Route? {
        func id(_ name: String) -> String? { accounts.first { $0.name == name }?.id }
        switch self {
        case .page(let route): return route
        case .account(let name, let row): return id(name).map { .account($0, transaction: row) }
        case .holding(let name, let symbol):
            return id(name).map { .holding(account: $0, symbol: symbol) }
        }
    }
}
