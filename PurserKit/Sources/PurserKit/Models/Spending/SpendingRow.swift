import Foundation

/// A line of "where it went".
public struct SpendingRow: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// By its path.
        case category(String)
        /// What is on a category itself and on none under it. Its path would list all of them, so
        /// it leads nowhere.
        case own
        /// By name. Nil for the transactions without one.
        case payee(String?)
        /// A sentence in place of rows.
        case note
        case total
    }

    /// Every total of spending is in the ledger's own currency.
    public static let currency = "USD"

    public let id: String
    public let kind: Kind
    public let name: String
    public let amount: Money?
    public let share: Share?
    /// Against the period before.
    public let difference: Money?
    /// `$447.49 more than November`
    public let change: String?
    /// Nil for a line that does not open.
    public let children: [SpendingRow]?

    init(
        id: String, kind: Kind, name: String, amount: Money? = nil, share: Share? = nil,
        difference: Money? = nil, change: String? = nil, children: [SpendingRow]? = nil
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.amount = amount
        self.share = share
        self.difference = difference
        self.change = change
        self.children = children
    }

    /// `Housing, 58%, $447.49 more than November, $3,073.58`
    public func spoken(_ values: Values) -> String {
        let amount = amount.map { values.spokenMoney($0, currency: SpendingRow.currency) }
        return [name, share?.label, change, amount].compactMap(\.self).joined(separator: ", ")
    }

    fileprivate func with(children: [SpendingRow]) -> SpendingRow {
        SpendingRow(
            id: id, kind: kind, name: name, amount: amount, share: share, difference: difference,
            change: change, children: children)
    }
}

/// Makes the lines from the server's answers.
struct SpendingRows {
    /// How far the read of what is under a category is.
    enum Children: Sendable {
        case loading
        case failed(String)
        case read([SpendingSummary.Group])
    }

    let values: Values
    /// `November`, as in "more than November".
    let previousName: String

    static let nothing = "No spending in this period."

    // MARK: Categories

    /// The largest first, each with what is under it, and the total. Empty without any spending.
    func categories(_ read: SpendingRead, children: (String) -> Children) -> [SpendingRow] {
        guard !read.bars.isEmpty else { return [] }
        let rows = read.bars.map { bar in
            SpendingRow(
                id: bar.key, kind: .category(bar.key), name: bar.name, amount: bar.total,
                share: values.share(bar.share, of: bar.total), difference: bar.change,
                change: bar.change.map(change),
                children: bar.hasChildren == true
                    ? lines(under: bar.key, bar.name, children) : nil)
        }
        return rows + [total(read.total)]
    }

    private func lines(
        under parent: String, _ name: String, _ children: (String) -> Children
    ) -> [SpendingRow] {
        func note(_ id: String, _ words: String) -> [SpendingRow] {
            [SpendingRow(id: "\(parent)#\(id)", kind: .note, name: words)]
        }
        switch children(parent) {
        case .loading: return note("loading", "Loading \(name) sub-categories…")
        case .failed(let sentence):
            return note("failed", "Could not load \(name) sub-categories: \(sentence)")
        case .read(let groups) where groups.isEmpty:
            return note("empty", "Nothing in \(name) in this period.")
        case .read(let groups):
            return groups.map { group in
                guard group.key != parent else {
                    return SpendingRow(
                        id: "\(parent)#own", kind: .own,
                        name: "\(name) (not in a sub-category)", amount: group.total)
                }
                return SpendingRow(
                    id: group.key, kind: .category(group.key), name: group.name,
                    amount: group.total,
                    children: group.hasChildren
                        ? lines(under: group.key, group.name, children) : nil)
            }
        }
    }

    // MARK: Payees

    /// The largest first, and the total of all of them, listed or not. No read of the server has a
    /// payee's share or change, so they come from two of its totals, exactly, as in the web app.
    func payees(_ read: SpendingSummary, before: SpendingSummary?) -> [SpendingRow] {
        guard !read.groups.isEmpty else { return [] }
        let earlier = Dictionary(
            (before?.groups ?? []).map { ($0.key, $0.total) }, uniquingKeysWith: { $1 })
        let rows = read.groups.map { group in
            let isNone = group.key == SpendingSummary.noPayee
            // Nothing, when the earlier list is whole and the payee is not in it. Not known, when
            // the list was cut short.
            let was = earlier[group.key] ?? (before?.isTruncated == false ? Money("0") : nil)
            let difference = was.flatMap { group.total.minus($0) }
            return SpendingRow(
                id: "payee:\(group.key)", kind: .payee(isNone ? nil : group.key),
                name: isNone ? "No payee" : group.name, amount: group.total,
                share: values.share(group.total.percent(of: read.grandTotal), of: group.total),
                difference: difference, change: difference.map(change))
        }
        return rows + [total(read.grandTotal)]
    }

    /// `The 50 largest payees are shown; 12 more are in the total.`
    static func leftOut(_ read: SpendingSummary, _ values: Values) -> String? {
        let more = read.groupCount - read.groups.count
        guard read.isTruncated, more > 0 else { return nil }
        let shown = values.count(read.groups.count, "largest payee is", "largest payees are")
        return "The \(shown) shown; \(values.count(more, "more is", "more are")) in the total."
    }

    // MARK: Both

    private func total(_ amount: Money) -> SpendingRow {
        SpendingRow(id: "#total", kind: .total, name: "Total", amount: amount)
    }

    private func change(_ difference: Money) -> String {
        values.change(difference, currency: SpendingRow.currency, from: previousName)
    }

    /// The rows whose name has `text` in it, and those with such a row under them. The total is of
    /// every row, so it is not under a part of them.
    static func matching(_ text: String, in rows: [SpendingRow]) -> [SpendingRow] {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return rows }
        return rows.compactMap { row in
            switch row.kind {
            case .note, .total: return nil
            case .category, .own, .payee: break
            }
            if row.name.localizedStandardContains(text) { return row }
            let found = matching(text, in: row.children ?? [])
            return found.isEmpty ? nil : row.with(children: found)
        }
    }
}

extension Money {
    /// What is left of it, exactly.
    func minus(_ other: Money) -> Money? { Money("\(decimal - other.decimal)") }

    /// How much of `whole` it is, in whole percent, a half rounded up. Nil when the whole is not
    /// positive; nothing for an amount that is negative.
    func percent(of whole: Money) -> Int? {
        guard !whole.isZero, !whole.isNegative else { return nil }
        if isNegative { return 0 }
        return Int("\((decimal * 100 / whole.decimal).rounded(to: 0))")
    }
}
