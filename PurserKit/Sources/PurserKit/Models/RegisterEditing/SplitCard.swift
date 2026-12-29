import Foundation

/// The lines of a split grouped by what they are, with their sums: what a chip's popover and a
/// split row's details show. All sums are exact.
public struct SplitCard: Hashable, Sendable {
    struct Input: Hashable, Sendable {
        let target: String
        let amount: Money
        var isWaiting = false
        var change: Change?
    }

    /// What a match changes on a line: the difference it takes, and what was scheduled before it.
    public struct Change: Hashable, Sendable {
        public let difference: Money
        /// Nil on a line that was added for the difference.
        public let scheduled: Money?
    }

    public struct Line: Hashable, Sendable {
        public let name: String
        public let amount: Money
        /// Whole percent of the total, on a split of one group whose lines all run its way.
        public let share: Int?
        public let isWaiting: Bool
        /// It books to the account the row is seen from.
        public let isThisAccount: Bool
        public let change: Change?
    }

    public struct Group: Hashable, Sendable {
        public enum Kind: String, Hashable, Sendable, CaseIterable {
            case income = "Income"
            case expenses = "Expenses"
            case transfers = "Transfers"
            case other = "Other"

            init(_ target: String) {
                if RowFields.account(target) != nil {
                    self = .transfers
                } else {
                    switch target.split(separator: ".").first {
                    case "income": self = .income
                    case "expenses": self = .expenses
                    default: self = .other
                    }
                }
            }
        }

        public let kind: Kind
        /// Nil when it has more digits than can be kept.
        public let subtotal: Money?
        public let lines: [Line]
    }

    public let groups: [Group]
    public let total: Money?
    /// `Deposited to Everyday Checking`
    public let totalLabel: String
    public let count: Int

    public var title: String { "Split into \(count) lines" }

    /// Nil without lines. `seenFrom` marks the lines that book to that account.
    init?(
        _ lines: [Input], account: String, names: PathNames, seenFrom: String? = nil,
        showsShares: Bool = true
    ) {
        guard !lines.isEmpty else { return nil }
        let total = Money.sum(lines.map(\.amount))
        let grouped = Dictionary(grouping: lines) { Group.Kind($0.target) }
        let hasShares =
            showsShares && grouped.count == 1 && total?.isZero == false
            && lines.allSatisfy { !$0.amount.isZero && $0.amount.isNegative == total?.isNegative }
        groups = Group.Kind.allCases.compactMap { kind in
            guard let found = grouped[kind] else { return nil }
            // Lines of one size stay in their order.
            let sorted = found.enumerated().sorted { a, b in
                let (left, right) = (a.element.amount.unsigned, b.element.amount.unsigned)
                return left == right ? a.offset < b.offset : left > right
            }.map(\.element)
            return Group(
                kind: kind, subtotal: Money.sum(found.map(\.amount)),
                lines: sorted.map { line in
                    Line(
                        name: names.splitLine(line.target, line.amount), amount: line.amount,
                        share: hasShares ? total.flatMap(line.amount.percentBySize) : nil,
                        isWaiting: line.isWaiting,
                        isThisAccount: seenFrom.map { line.target == "[\($0)]" } ?? false,
                        change: line.change)
                })
        }
        self.total = total
        count = lines.count
        let isIn = total.map { !$0.isNegative && !$0.isZero } ?? false
        totalLabel = "\(isIn ? "Deposited to" : "Paid from") \(names.name(account))"
    }

    public static let waiting = "waiting for its bank transaction"
    public static let thisAccount = "this account"

    /// As VoiceOver reads it.
    public func spoken(_ values: Values, currency: String) -> String {
        func money(_ amount: Money?) -> String {
            values.spokenMoney(amount, currency: currency, sign: .always)
        }
        let isGrouped = groups.count > 1
        let parts = groups.flatMap { group -> [String] in
            let lines = group.lines.map { line in
                [
                    "\(line.name) \(money(line.amount))", line.share.map { values.percent($0) },
                    line.isWaiting ? Self.waiting : nil,
                    line.isThisAccount ? Self.thisAccount : nil,
                ].compactMap(\.self).joined(separator: ", ")
            }
            return isGrouped
                ? [
                    "\(group.kind.rawValue) \(money(group.subtotal)): "
                        + lines.joined(separator: ", ")
                ] : lines
        }
        return "\(title): " + (parts + ["\(totalLabel) \(money(total))"]).joined(separator: "; ")
    }
}

extension PathNames {
    /// A category's name, or `To Savings` for a line that moves money there.
    func splitLine(_ target: String, _ amount: Money) -> String {
        guard let account = RowFields.account(target) else { return name(target) }
        let isFrom = !amount.isNegative && !amount.isZero
        return "\(isFrom ? "From" : "To") \(name(account))"
    }
}

extension Money {
    /// Whole percent of the two sizes, whatever their signs, a half rounded up. Nil of nothing.
    func percentBySize(of total: Money) -> Int? {
        guard !total.isZero else { return nil }
        // Not through `Money`: a quotient can have more digits than it takes.
        return Int("\((unsigned.decimal * 100 / total.unsigned.decimal).rounded(to: 0))")
    }
}
