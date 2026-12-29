import PurserKit

/// A choice a page adds to its filter.
struct FilterChoice: Hashable, Identifiable {
    struct Option: Hashable {
        let value: String
        let label: String
    }

    let id: String
    let label: String
    /// Empty for a choice that is on or off.
    var options: [Option] = []
    /// For one of many: a field that completes their names.
    var list: CategoryList?
    /// A payee by name: a field that offers the household's.
    var isPayee = false

    /// On or off: "Show Voided".
    static func toggle(_ id: String, _ label: String) -> FilterChoice {
        FilterChoice(id: id, label: label, options: [])
    }

    /// One of several, or any.
    static func one(_ id: String, _ label: String, of options: [Option]) -> FilterChoice {
        FilterChoice(id: id, label: label, options: options)
    }

    /// One of a long list, or any: "Category".
    static func one(_ id: String, _ label: String, from list: CategoryList) -> FilterChoice {
        FilterChoice(id: id, label: label, list: list)
    }

    static func payee(_ id: String, _ label: String) -> FilterChoice {
        FilterChoice(id: id, label: label, isPayee: true)
    }

    static let on = "true"
}

/// What a page can be filtered by.
struct FilterOptions: Hashable {
    /// Nil on a page that shows one account.
    var accounts: [AccountFilter.Account]?
    /// The ledger's day, on a page with a date range.
    var today: LedgerDay?
    var choices: [FilterChoice] = []
}

/// What a page is filtered by.
struct PageFilter: Hashable {
    enum Token: Hashable {
        case accounts(AccountFilter.Token)
        case dates
        case choice(String)
    }

    var accounts = AccountFilter()
    var dates = DayRange()
    /// By the choice's `id`; a choice that is not here is off, or any.
    var choices: [String: String] = [:]

    var isEmpty: Bool { self == PageFilter() }

    func tokens(_ options: FilterOptions) -> [Token] {
        (dates.isAny ? [] : [.dates])
            + options.choices.filter { choices[$0.id] != nil }.map { .choice($0.id) }
            + accounts.tokens.map { .accounts($0) }
    }

    func words(_ token: Token, _ options: FilterOptions, _ values: Values) -> String {
        switch token {
        case .accounts(let token):
            return accounts.words(token, accounts: options.accounts ?? [], values: values)
        case .dates:
            return values.range(dates)
        case .choice(let id):
            guard let choice = options.choices.first(where: { $0.id == id }) else { return id }
            if let list = choice.list {
                let chosen = list.choices.first { $0.value == choices[id] }
                return chosen.map { "\(choice.label): \($0.label)" } ?? choice.label
            }
            if choice.isPayee { return "\(choice.label): \(choices[id] ?? "")" }
            return choice.options.first { $0.value == choices[id] }?.label ?? choice.label
        }
    }

    mutating func remove(_ token: Token) {
        switch token {
        case .accounts(let token): accounts.remove(token)
        case .dates: dates = DayRange()
        case .choice(let id): choices[id] = nil
        }
    }
}
