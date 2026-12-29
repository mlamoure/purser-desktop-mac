import Foundation
import PurserAPI

/// A transaction in one of the Overview's lists, which are read across every account.
public struct OverviewRow: Hashable, Sendable, Identifiable {
    /// A split's line: "Groceries", "To Savings".
    public struct Line: Hashable, Sendable {
        public let name: String
        public let amount: Money?
        /// An account line that no bank row matches yet.
        public let isWaiting: Bool
    }

    public let id: String
    public let day: LedgerDay?
    /// The payee, or "Transfer to Savings".
    public let name: String
    /// Under a transfer's name: its payee and memo.
    public let detail: String?
    public let account: String
    /// Nil while the accounts are not read.
    public let accountID: String?
    /// "Groceries", "Groceries +2" for a split, "Transfer" for a row named by its transfer.
    public let category: String?
    public let split: [Line]
    /// Signed for the row's own account.
    public let amount: Money?
    public let currency: String
    public let isEstimate: Bool
    public let needsReview: Bool
    public let isPending: Bool
    /// "Paid Rent (monthly)", "Expected from Rent (monthly)".
    public let schedule: String?
    /// The schedule it comes from, or paid.
    public let scheduleID: String?
    /// It has not happened yet.
    public let isExpected: Bool

    /// `names` are those of accounts and categories; `estimated` the schedules whose amounts are.
    init(
        _ row: Components.Schemas.TransactionOut, names: PathNames,
        accounts: [String: Components.Schemas.AccountOut], estimated: Set<String> = []
    ) {
        let own = row.accountPath.flatMap { accounts[$0] }
        let other = row.isTransfer ? row.transferAccountPath : nil
        var amount = row.amount.flatMap(Money.init)
        // Read without an account, a transfer comes as its size alone: it shows from the side the
        // money leaves.
        if other != nil, row.splitAccountPath == nil, let size = amount, !size.isNegative {
            amount = size.negated
        }
        let isMoneyIn = amount.map { !$0.isNegative && !$0.isZero } ?? false
        let transfer = other.map { PathNames.transfer(names.name($0), moneyIn: isMoneyIn) }
        let isSplit = (row.splitLines ?? 0) > 0
        // A split keeps its payee, as in the register.
        let title = isSplit ? nil : transfer

        id = row.id
        day = LedgerDay(row.date)
        name =
            title ?? [row.payee, row.description].compactMap(\.self).first { !$0.isEmpty }
            ?? Values.missing
        detail = title.flatMap { Self.detail(payee: row.payee, memo: row.memo, under: $0) }
        account = row.accountPath.map(names.name) ?? Values.missing
        accountID = own?.id
        split = (row.splitBrief ?? []).map { Line($0, names: names) }
        if let transfer {
            category = title == nil ? transfer : "Transfer"
        } else if isSplit {
            category = Self.summary(split, of: amount) ?? "Split (\(row.splitLines ?? 0))"
        } else {
            category = row.categoryPath.map(names.name)
        }
        self.amount = amount
        currency = own?.currency ?? "USD"
        isEstimate = row.scheduleId.map(estimated.contains) ?? false
        needsReview = row.needsReview
        isPending = row.status == "pending"
        isExpected = row.status == "expected"
        scheduleID = row.schedule?.id ?? row.scheduleId
        schedule = row.schedule.map { schedule in
            let isPaid = row.scheduleId == nil || row.status == "posted"
            return "\(isPaid ? "Paid" : "Expected from") \(schedule.name) (\(schedule.cadence))"
        }
    }

    /// The payee and the memo, without a repeat of the name or of each other.
    static func detail(payee: String?, memo: String?, under name: String) -> String? {
        var said: Set = [name.lowercased()]
        let parts = [payee, memo].compactMap {
            $0?.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty && said.insert($0.lowercased()).inserted }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The main line and how many others there are: "Groceries +2". The main line is the largest
    /// that runs the row's way, or the largest of all.
    static func summary(_ lines: [Line], of amount: Money?) -> String? {
        func largest(_ lines: [Line]) -> Line? {
            // The first of equal lines, as on the web.
            lines.reduce(nil) { best, line in
                guard let best else { return line }
                return line.size > best.size ? line : best
            }
        }
        let alike = lines.filter { line in
            guard let own = line.amount, let amount, !own.isZero, !amount.isZero else {
                return false
            }
            return own.isNegative == amount.isNegative
        }
        guard let main = largest(alike) ?? largest(lines) else { return nil }
        return lines.count > 1 ? "\(main.name) +\(lines.count - 1)" : main.name
    }

    /// Whether the row changed. That its amount is an estimate can be known a moment after the row,
    /// and is no change of it.
    public func differs(from other: OverviewRow) -> Bool {
        day != other.day || name != other.name || detail != other.detail
            || account != other.account || category != other.category || split != other.split
            || amount != other.amount || needsReview != other.needsReview
            || isPending != other.isPending || isExpected != other.isExpected
            || schedule != other.schedule
    }

    // MARK: Words

    /// The amount in the list: money in has a plus, an estimate its mark.
    public func amountText(_ values: Values) -> String {
        if isEstimate { return values.estimate(amount, currency: currency) }
        return values.money(amount, currency: currency, sign: sign)
    }

    private var sign: Values.SignStyle { amount?.isNegative == false ? .always : .automatic }

    /// What stands quietly beside the category.
    public var marks: [String] {
        [needsReview ? "Needs review" : nil, isPending ? "Pending" : nil].compactMap(\.self)
    }

    /// The split's lines in one sentence: "Groceries -$80.00; Utilities -$40.00".
    public func splitText(_ values: Values) -> String? {
        if split.isEmpty { return nil }
        return split.map { line in
            "\(line.name) \(values.money(line.amount, currency: currency))"
                + (line.isWaiting ? " (waiting for its bank transaction)" : "")
        }.joined(separator: "; ")
    }

    /// The row as VoiceOver reads it.
    public func spoken(_ values: Values, withCategory: Bool) -> String {
        let money = values.spokenMoney(
            amount, currency: currency, sign: sign, estimated: isEstimate)
        var parts = [values.day(day, .long), name, detail]
        if withCategory { parts.append(category) }
        parts += [account, amount == nil ? "no amount" : money]
        parts += marks.map { $0.lowercased() }
        parts += [schedule, splitText(values).map { "Split: \($0)" }]
        return parts.compactMap(\.self).joined(separator: ", ")
    }
}

extension OverviewRow.Line {
    init(_ line: Components.Schemas.SplitBriefLine, names: PathNames) {
        amount = Money(line.amount)
        isWaiting = line.unbacked ?? false
        if line.target.hasPrefix("["), line.target.hasSuffix("]") {
            let isMoneyIn = amount.map { !$0.isNegative && !$0.isZero } ?? false
            let account = names.name(String(line.target.dropFirst().dropLast()))
            name = "\(isMoneyIn ? "From" : "To") \(account)"
        } else {
            name = names.name(line.target)
        }
    }

    fileprivate var size: Money {
        guard let amount else { return Money("0")! }
        return amount.isNegative ? amount.negated : amount
    }
}
