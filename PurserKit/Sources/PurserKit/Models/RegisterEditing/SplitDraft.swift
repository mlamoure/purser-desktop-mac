import Foundation

/// The lines of a row's split while they are edited. Amounts have the row's own sign: negative is
/// money out. A port of the web's `SplitEditor.tsx`.
public struct SplitDraft: Hashable, Sendable {
    public struct Line: Hashable, Sendable, Identifiable {
        /// Only for the editor: it follows a line that others are added before.
        public let id: UUID
        /// A category's path, or `[account path]`.
        public fileprivate(set) var category: String
        public fileprivate(set) var amount: Money?
        public fileprivate(set) var memo: String
        /// The bank rows on the line's account that it is matched to.
        public fileprivate(set) var backing: Set<String> = []
        public fileprivate(set) var takesDifference = false
        /// The line as the server has it, while it is still that line.
        fileprivate var saved: SavedSplit.Line?

        fileprivate init(category: String = "", amount: Money? = nil, memo: String = "") {
            id = UUID()
            self.category = category
            self.amount = amount
            self.memo = memo
        }

        /// The account it moves money to or from.
        public var account: String? { RowFields.account(category) }

        /// What the server says of the line: nil for one that is new or was changed since.
        var standing: SavedSplit.Line? {
            guard let saved, saved.target == category, saved.amount == amount,
                Set(saved.backingIDs ?? []) == backing
            else { return nil }
            return saved
        }

        /// What a bank row on its account has to amount to.
        public var wanted: Money? {
            guard account != nil, let amount, !amount.isZero else { return nil }
            return amount.negated
        }
    }

    public private(set) var lines: [Line]
    /// The row's amount, which the lines have to add up to.
    public var total: Money?
    /// The account the split is on: from another account's register it is not the one in view.
    public let account: String
    /// The row has a split already.
    public let isSaved: Bool
    private let savedTotal: Money?

    /// A new split starts with what the row is now, and a line to put the rest on.
    init(_ row: RegisterTransaction, account: String) {
        self.account = account
        isSaved = false
        total = row.amount
        savedTotal = row.amount
        lines = [Line(category: row.categoryPath ?? "", amount: row.amount), Line()]
    }

    /// Nil when the row has no split.
    init?(_ saved: SavedSplit) {
        guard let split = saved.split else { return nil }
        account = split.accountPath
        isSaved = true
        total = saved.amount
        savedTotal = saved.amount
        lines = split.lines.map(Self.line)
    }

    /// A recommended split, to change before it is accepted.
    init(_ recommended: [SavedSplit.Line], total: Money?, account: String) {
        self.account = account
        isSaved = false
        self.total = total
        savedTotal = total
        lines = recommended.map(Self.line)
        for place in lines.indices { lines[place].saved = nil }
    }

    private static func line(_ saved: SavedSplit.Line) -> Line {
        var line = Line(category: saved.target, amount: saved.amount, memo: saved.memo ?? "")
        line.backing = Set(saved.backingIDs ?? [])
        line.takesDifference = saved.takesDifference ?? false
        line.saved = saved
        return line
    }

    // MARK: Changes

    public subscript(id: Line.ID) -> Line? { lines.first { $0.id == id } }

    private mutating func change(_ id: Line.ID, _ change: (inout Line) -> Void) {
        if let place = lines.firstIndex(where: { $0.id == id }) { change(&lines[place]) }
    }

    /// Another account has other bank rows, and only a category can take a difference.
    public mutating func setCategory(_ category: String, of id: Line.ID) {
        change(id) { line in
            guard line.category != category else { return }
            line.category = category
            line.backing = []
            if line.account != nil { line.takesDifference = false }
        }
    }

    public mutating func setAmount(_ amount: Money?, of id: Line.ID) {
        change(id) { $0.amount = amount }
    }

    public mutating func setMemo(_ memo: String, of id: Line.ID) { change(id) { $0.memo = memo } }

    public mutating func setBacking(_ rows: Set<String>, of id: Line.ID) {
        change(id) { $0.backing = rows }
    }

    /// One line at most takes the difference.
    public mutating func setTakesDifference(_ takes: Bool, of id: Line.ID) {
        for place in lines.indices {
            lines[place].takesDifference =
                lines[place].id == id && takes && lines[place].account == nil
        }
    }

    @discardableResult public mutating func add() -> Line.ID {
        lines.append(Line())
        return lines[lines.count - 1].id
    }

    public mutating func remove(_ id: Line.ID) { lines.removeAll { $0.id == id } }

    /// Puts what is left on the last line, when that has no amount yet: it is the remainder.
    public mutating func fillLast() {
        guard let last = lines.last, last.amount == nil, let left, !left.isZero else { return }
        setAmount(left, of: last.id)
    }

    /// Puts what is left on Uncategorized, on the line that has it already if there is one.
    public mutating func putRest() {
        guard let left, !left.isZero else { return }
        let category = left.isNegative ? "expenses.uncategorized" : "income.uncategorized"
        if let line = lines.first(where: { $0.category == category }) {
            guard let amount = Money.sum([line.amount ?? .zero, left]) else { return }
            amount.isZero ? remove(line.id) : setAmount(amount, of: line.id)
        } else if let line = lines.first(where: { $0.category.isEmpty && $0.amount == nil }) {
            setCategory(category, of: line.id)
            setAmount(left, of: line.id)
        } else {
            lines.append(Line(category: category, amount: left))
        }
    }

    // MARK: Whether it can be saved

    /// What the lines leave of the row's amount. Nil without one.
    public var left: Money? {
        total.flatMap { Money.sum([$0] + lines.compactMap { $0.amount?.negated }) }
    }

    /// Why it cannot be saved.
    public var problem: String? {
        if lines.count < 2 { return "A split needs at least two lines." }
        if lines.contains(where: { $0.category.isEmpty }) {
            return "Each line needs a category or an account."
        }
        if lines.contains(where: { $0.amount.map { $0.isZero || !$0.isStorable } ?? true }) {
            return "Each line needs an amount."
        }
        if left?.isZero != true { return "The lines must add up to the transaction's amount." }
        return nil
    }

    public var changesTotal: Bool { total != savedTotal }

    // MARK: Sending it

    /// `reviewed` for a posted row's split: a line whose bank rows were merged and are still the
    /// same leaves them out, because one merge can cover other splits too, and the server then
    /// keeps it or says why it cannot.
    func body(reviewed: Bool) -> [JSONValue] {
        lines.map { line in
            var body: [String: JSONValue] = [
                "category": .string(line.category),
                "amount": .string((line.amount ?? .zero).string),
            ]
            if case .string(let memo) = JSONValue.text(line.memo) { body["memo"] = .string(memo) }
            if line.takesDifference { body["takes_difference"] = true }
            let isMergeKept =
                reviewed && line.saved?.mergeID != nil && line.saved?.target == line.category
                && Set(line.saved?.backingIDs ?? []) == line.backing
            if !isMergeKept {
                body["backing_ids"] = .array(
                    line.account == nil ? [] : line.backing.sorted().map { .string($0) })
            }
            return .object(body)
        }
    }

    /// The reviewed edit of a posted split.
    var correction: [String: JSONValue] {
        var body: [String: JSONValue] = [
            "account": .string(account), "lines": .array(body(reviewed: true)),
        ]
        if changesTotal { body["amount"] = .money(total) }
        return body
    }

    /// The lines as the card of a recommended split takes them.
    var decision: JSONValue {
        [
            "decision": "edit_then_accept",
            "edits": [
                "lines": .array(
                    lines.map { line in
                        [
                            "target": .string(line.category),
                            "amount": .string((line.amount ?? .zero).string),
                            "memo": .text(line.memo),
                            "backing_ids": .array(line.backing.sorted().map { .string($0) }),
                        ]
                    })
            ],
        ]
    }

    /// `Left to assign: -$0.10`
    public func leftWords(_ values: Values, currency: String) -> String {
        "Left to assign: \(values.money(left, currency: currency))"
    }

    public static let removeQuestion = "Remove this split?"
    public static let removeDetail =
        "The row goes back to one category, Uncategorized, and the bank transactions that "
        + "backed its account lines come back as they were."
}

/// What a line that moves money to another account waits for there, or is matched to.
public struct SplitLineState: Hashable, Sendable {
    public enum Release: Hashable, Sendable {
        /// Takes back what Purser matched on its own.
        case detach(suggestion: String)
        /// Of an entry that was only kept, nothing was matched.
        case unmerge(merge: String, isKept: Bool, question: String)

        /// What its button says.
        public var title: String {
            if case .unmerge(_, true, _) = self { "Undo Keep" } else { "Undo Match" }
        }

        /// What it asks first, if it does.
        public var ask: String? {
            guard case .unmerge(_, let isKept, _) = self else { return nil }
            return isKept ? "Undo Keep?" : "Undo match?"
        }
    }

    public let words: String
    public let release: Release?

    init?(_ line: SplitDraft.Line, in context: RegisterContext) {
        guard let saved = line.standing, let path = line.account else { return nil }
        let account = context.names.name(path)
        let rows = saved.backingIDs?.count ?? 0
        if let automatic = saved.backedAutomatically {
            let day = context.day(LedgerDay(String(automatic.at.prefix(10))))
            words = "Matched to a bank transaction on \(account), automatically on \(day)."
            release = .detach(suggestion: automatic.suggestionID)
            return
        }
        let kept = saved.mergeKind == "kept"
        let isEarlier = rows > 0 && saved.mergeKind != "feed_rows"
        if isEarlier {
            words =
                rows == 1
                ? "Matched in an earlier version of Purser: its bank transaction is folded into "
                    + "this split, so the money on \(account) counts once and the entry waits for "
                    + "nothing. Unchecking it brings it back, and the entry then waits."
                : "Matched in an earlier version of Purser: its bank transactions are folded into "
                    + "this split, so the money on \(account) counts once and the entry waits for "
                    + "nothing. Unchecking them brings them back, and the entry then waits."
        } else if kept {
            words = "Kept: a split entry on \(account) whose bank transaction will not come."
        } else if rows > 0 {
            words =
                "Matched to \(rows == 1 ? "a bank transaction" : "\(rows) bank transactions") on "
                + "\(account)."
        } else if saved.unbacked == true {
            words =
                "A split entry on \(account), waiting for its bank transaction."
                + (saved.suggestionID == nil
                    ? "" : " A bank transaction may match it: see Needs Attention.")
        } else {
            return nil
        }
        release = saved.mergeID.map {
            .unmerge(
                merge: $0, isKept: isEarlier || kept,
                question: isEarlier && kept
                    ? "Only the note that this line was kept goes. Its bank transaction stays "
                        + "folded into this split, and the line stays matched."
                    : "The split entry is back on its account, waiting for its bank transaction.")
        }
    }

    public static let detachHelp =
        "The bank transaction comes back as it was and is never matched to this entry again "
        + "automatically"
}

/// A bank row that a split's account line could be matched to, as the list shows it.
public struct BackingChoice: Hashable, Sendable, Identifiable {
    public let id: String
    public let date: String
    public let name: String
    public let amount: String
    public let spoken: String
    /// `matched to it`
    public let note: String?

    init(_ row: BackingRow, in context: RegisterContext) {
        id = row.id
        date = context.day(row.date)
        name = row.payee?.nonblank ?? row.description?.nonblank ?? Values.missing
        amount = context.values.money(row.amount, currency: context.currency)
        note = row.backing ? "matched to it" : nil
        spoken = [
            name, context.values.spokenMoney(row.amount, currency: context.currency),
            context.values.day(row.date, .long), note,
        ].compactMap(\.self).joined(separator: ", ")
    }

    public static let heading =
        "Bank transactions on this account that match this split entry (counted once)"
    public static let none =
        "No bank transaction on this account near the date. Until one arrives, the line is a split "
        + "entry there, waiting for it."
}
