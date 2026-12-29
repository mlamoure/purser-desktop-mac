import Foundation

/// The groups of the Categories step, in their order.
public enum ImportCategoryGroup: Int, CaseIterable, Sendable {
    case unplaced, created, matched

    public var title: String {
        switch self {
        case .unplaced: "Can't be placed"
        case .created: "Will be created"
        case .matched: "Goes to a category you have"
        }
    }
}

extension ImportCategory {
    func group(_ request: ImportRequest, known: Set<String>) -> ImportCategoryGroup {
        switch request.place(of: name) {
        case .own:
            if error != nil { return .unplaced }
            return resolvesTo.allSatisfy(\.exists) ? .matched : .created
        case .noCategory, .balanceAdjustment: return .matched
        case .category(let path): return known.contains(path) ? .matched : .created
        }
    }

    /// The commit would refuse it.
    func isUnplaced(_ request: ImportRequest) -> Bool {
        error != nil && request.place(of: name) == .own
    }
}

/// A category's row in the Categories step.
public struct ImportCategoryRow: Identifiable, Hashable, Sendable {
    public let category: ImportCategory
    public let group: ImportCategoryGroup
    public let lines: String
    public let total: String
    /// Its choice in `ImportCategoryRow.list`; nil while it cannot be placed.
    public let value: String?
    /// The line under the field.
    public let outcome: String
    /// What the field lists before the categories.
    let first: [Offer]

    struct Offer: Hashable, Sendable {
        let value: String
        let name: String
    }

    public var id: String { category.name }
    /// Longer than there is room for in a row.
    public var hasLongOutcome: Bool { outcome.count > 36 }

    // No path has a colon.
    private static let own = ":own"
    private static let none = ":none"
    private static let balance = ":balance"

    init(
        _ category: ImportCategory, request: ImportRequest, known: Set<String>, names: PathNames,
        currency: String, values: Values
    ) {
        self.category = category
        group = category.group(request, known: known)
        lines = values.number(category.entries)
        total = values.money(category.total, currency: currency)
        let place = request.place(of: category.name)

        var first: [Offer] = []
        if category.error == nil {
            let path = category.resolvesTo.first?.path
            let isNew = !category.resolvesTo.allSatisfy(\.exists)
            let name = path.map { (isNew ? "New: " : "") + values.path($0, names) }
            first.append(Offer(value: Self.own, name: name ?? "Its own name"))
        }
        if case .category(let path) = place, !known.contains(path) {
            first.append(Offer(value: path, name: "New: " + values.path(path, names)))
        }
        self.first = first

        switch place {
        case .own: value = category.error == nil ? Self.own : nil
        case .noCategory: value = Self.none
        case .balanceAdjustment: value = Self.balance
        case .category(let path): value = path
        }

        outcome =
            switch place {
            case .own where category.error != nil:
                "This name can't become a category."
            case .own where category.resolvesTo.count > 1:
                category.resolvesTo.map { target in
                    let isIn = !target.total.isNegative && !target.total.isZero
                    return "Money \(isIn ? "in" : "out") goes to \(values.path(target.path, names))"
                }.joined(separator: "; ")
            case .category(category.existing?.path): "Same name"
            default: ""
            }
    }

    /// What its field offers: its own path, the categories, and the two that are none.
    public func list(_ categories: CategoryList) -> CategoryList {
        categories.between(
            first: first.map { ($0.value, $0.name) },
            last: [
                (Self.none, "No category"),
                (Self.balance, "Balance adjustment, not spending or income"),
            ])
    }

    static func place(of value: String) -> ImportPlace {
        switch value {
        case own: .own
        case none: .noCategory
        case balance: .balanceAdjustment
        default: .category(value)
        }
    }
}
