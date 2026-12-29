import Foundation

/// What a new budget could hold, from what was spent: `GET /budgets/suggest`.
public struct BudgetSuggestions: Decodable, Hashable, Sendable {
    public struct Row: Decodable, Hashable, Sendable, Identifiable {
        public struct Amount: Decodable, Hashable, Sendable {
            public let period: BudgetPeriod
            public let amount: Money
            public let basis: String
        }

        public let category: String
        public let kind: BudgetKind
        /// 1 for a root category.
        public let depth: Int
        /// Its figures include those of the categories under it.
        public let rollup: Bool
        public let low: Money?
        public let high: Money?
        public let suggested: Amount?

        public var id: String { category }

        public func basis(_ values: Values) -> String {
            guard let suggested else { return "" }
            let words = BudgetWords.basis(suggested.basis)
            guard suggested.basis == "median_month", let low, let high, low != high else {
                return words
            }
            return "\(words) (months ranged \(values.budgetMoney(low)) to "
                + "\(values.budgetMoney(high)))"
        }
    }

    public let months: Int
    public let lookback: Int
    /// The categories with a suggestion: spending first, each kind in the order of its tree.
    public let rows: [Row]

    private enum CodingKeys: String, CodingKey {
        case months, rows
        case lookback = "lookback_months"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        months = try container.decode(Int.self, forKey: .months)
        lookback = try container.decode(Int.self, forKey: .lookback)
        rows = try container.decode([Row].self, forKey: .rows).filter { $0.suggested != nil }
            .sorted {
                ($0.kind == .income ? 1 : 0, $0.category)
                    < ($1.kind == .income ? 1 : 0, $1.category)
            }
    }

    public static func request(lookback: Int) -> APIRequest {
        .get("/budgets/suggest", query: [("lookback_months", String(lookback))])
    }

    public static let nothing =
        "No complete months of spending yet, so there is nothing to suggest. Start blank instead, "
        + "or come back after a month of activity."
}

/// A new budget while it is filled in.
public struct NewBudgetForm: Sendable {
    public enum Start: String, Hashable, Sendable, CaseIterable {
        case history, copy, blank

        public var label: String {
            switch self {
            case .history: "Spending history"
            case .copy: "A copy of another budget"
            case .blank: "Blank"
            }
        }
    }

    /// One suggested line, as it is now.
    public struct Draft: Hashable, Sendable {
        public var isIncluded: Bool
        public var period: BudgetPeriod
        public var amount: Money?
    }

    public struct Problem: Error, Equatable {
        public let field: String
        public let sentence: String
    }

    public static let lookbacks = [3, 6, 12]
    public static let nameLength = 200

    public var name = ""
    public var start: Start
    public var lookback = 12
    public var copyFrom: Budget.ID?
    public var activates: Bool
    /// The budgets one can copy.
    public let budgets: [Budget]
    /// The month a person chose. Until then a copy starts when its source does.
    private var chosenMonth: LedgerDay?
    private let today: LedgerDay
    /// What was read, and what a person changed of it, by the months looked back on.
    private var suggestions: [Int: BudgetSuggestions] = [:]
    private var edits: [Int: [String: Draft]] = [:]

    public init(budgets: [Budget], today: LedgerDay, copying source: Budget.ID? = nil) {
        self.budgets = budgets.filter { !$0.isArchived }
        self.today = today
        start = source == nil ? .history : .copy
        copyFrom = source ?? self.budgets.first?.id
        activates = !budgets.contains(where: \.isActive)
    }

    public var month: LedgerDay {
        get {
            let source = start == .copy ? budgets.first { $0.id == copyFrom } : nil
            return chosenMonth ?? source?.startsOn.monthStart ?? today.monthStart
        }
        set { chosenMonth = newValue.monthStart }
    }

    // MARK: Suggestions

    public var suggested: BudgetSuggestions? { suggestions[lookback] }

    public mutating func take(_ read: BudgetSuggestions) { suggestions[read.lookback] = read }

    public subscript(category: String) -> Draft {
        get {
            if let edited = edits[lookback]?[category] { return edited }
            guard let row = suggested?.rows.first(where: { $0.category == category }),
                let amount = row.suggested
            else { return Draft(isIncluded: false, period: .monthly, amount: nil) }
            // Straight under a root, so that all spending counts once and none twice. A root is
            // ticked only when nothing under it has activity.
            let isTop = row.depth == 2 || (row.depth == 1 && !row.rollup)
            return Draft(
                isIncluded: isTop && !amount.amount.isZero && !amount.amount.isNegative,
                period: amount.period, amount: amount.amount)
        }
        set { edits[lookback, default: [:]][category] = newValue }
    }

    private var included: [BudgetSuggestions.Row] {
        (suggested?.rows ?? []).filter { self[$0.category].isIncluded }
    }

    /// "From 12 complete months. 9 of 25 categories ticked."
    public var suggestionWords: String {
        guard let suggested else { return "" }
        let months = suggested.months
        let from =
            months < suggested.lookback
            ? "Only \(months) complete month\(months == 1 ? "" : "s") of history so far."
            : "From \(months) complete months."
        return "\(from) \(included.count) of \(suggested.rows.count) categories ticked."
    }

    // MARK: Saving

    public var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    public var problem: Problem? {
        if trimmedName.isEmpty {
            return Problem(field: "name", sentence: "Give the budget a name.")
        }
        if start == .copy, copyFrom == nil {
            return Problem(field: "copy", sentence: "Choose the budget to copy.")
        }
        if start == .history,
            included.contains(where: { self[$0.category].amount.map(\.isNegative) ?? true })
        {
            return Problem(
                field: "lines", sentence: "Every ticked category needs an amount.")
        }
        return nil
    }

    public var request: APIRequest {
        var body: [String: JSONValue] = [
            "name": .string(trimmedName), "starts_on": .string(month.iso),
            "activate": .bool(activates),
        ]
        if start == .copy, let copyFrom { body["copy_from"] = .string(copyFrom) }
        if start == .history, !included.isEmpty {
            body["lines"] = .array(
                included.map { row in
                    let draft = self[row.category]
                    return BudgetEntry(
                        category: row.category, period: draft.period, amount: draft.amount,
                        // From the budget's first month, not from the current one.
                        from: BudgetView.firstDay(draft.period, startsOn: month)
                    ).json
                })
        }
        return .json("POST", "/budgets", .object(body))
    }
}
