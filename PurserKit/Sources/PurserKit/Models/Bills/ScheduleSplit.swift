import Foundation

/// The lines a matched transaction is split into, as the form holds them. A port of the web's
/// `ScheduleLines.tsx`.
public struct ScheduleSplit: Hashable, Sendable {
    public struct Line: Hashable, Sendable, Identifiable {
        /// Only for the form: it follows a line that others are added before.
        public let id: UUID
        /// A category's path, or `[account path]`.
        public var category: String?
        public var amount: Money?
        public var memo: String
        public var takesDifference: Bool
        public var fromLoanTerms: Bool

        public init(
            category: String? = nil, amount: Money? = nil, memo: String = "",
            takesDifference: Bool = false, fromLoanTerms: Bool = false
        ) {
            id = UUID()
            self.category = category
            self.amount = amount
            self.memo = memo
            self.takesDifference = takesDifference
            self.fromLoanTerms = fromLoanTerms
        }

        var isTransfer: Bool { category?.hasPrefix("[") ?? false }

        /// Whether it says the same as another, whichever line it is.
        fileprivate func isSame(as other: Line) -> Bool {
            category == other.category && amount == other.amount && memo == other.memo
                && takesDifference == other.takesDifference
                && fromLoanTerms == other.fromLoanTerms
        }
    }

    public private(set) var lines: [Line] = []
    /// `line`, `category` or `ask`.
    public var onDifference = "line" {
        didSet { if onDifference != oldValue { differenceCategory = nil } }
    }
    /// Where the difference goes with `category`. With `line` the server may still name a line's
    /// target here, from before lines were marked.
    public var differenceCategory: String?

    public init() {}

    init(_ schedule: Schedule) {
        onDifference = schedule.onDifference
        differenceCategory = schedule.differenceTarget
        let all = schedule.lines
        // An older way to mark the line: by its category.
        let named =
            onDifference == "line" && !all.contains(where: \.takesDifference)
            ? schedule.differenceTarget.flatMap { target in
                all.firstIndex { $0.category == target && !target.hasPrefix("[") }
            } : nil
        lines = all.enumerated().map { place, line in
            Line(
                category: line.category, amount: line.amount, memo: line.memo ?? "",
                takesDifference: line.takesDifference || place == named,
                fromLoanTerms: line.fromLoanTerms)
        }
    }

    public var isEmpty: Bool { lines.isEmpty }

    public subscript(id: Line.ID) -> Line? {
        get { lines.first { $0.id == id } }
        set {
            guard let newValue, let place = lines.firstIndex(where: { $0.id == id }) else { return }
            lines[place] = newValue
            // The difference goes to a category.
            if newValue.isTransfer { lines[place].takesDifference = false }
            keepTarget()
        }
    }

    /// Two empty lines, the fewest a split has.
    public mutating func start() {
        if lines.isEmpty { lines = [Line(), Line()] }
    }

    public mutating func add() { lines.append(Line()) }

    public mutating func remove(_ id: Line.ID) {
        lines.removeAll { $0.id == id }
        keepTarget()
    }

    public mutating func removeAll() {
        lines = []
        keepTarget()
    }

    /// The lines of a transaction's split, in place of these.
    public mutating func use(_ lines: [Line]) {
        self.lines = lines
        keepTarget()
    }

    /// One line at most takes the difference.
    public mutating func mark(_ id: Line.ID, takesDifference: Bool) {
        for place in lines.indices {
            lines[place].takesDifference = lines[place].id == id && takesDifference
        }
        differenceCategory = nil
    }

    private mutating func keepTarget() {
        if onDifference == "line", !lines.contains(where: { $0.category == differenceCategory }) {
            differenceCategory = nil
        }
    }

    /// Why it cannot be saved. No lines at all is no problem.
    public var problem: String? {
        if lines.isEmpty { return nil }
        if lines.count < 2 { return "A split needs two or more lines." }
        if lines.contains(where: { ($0.category ?? "").isEmpty || $0.amount?.isZero ?? true }) {
            return "Each line needs a category or account and an amount."
        }
        let marked = lines.filter(\.fromLoanTerms)
        if !marked.isEmpty, marked.count != 2 || marked.count(where: \.isTransfer) != 1 {
            return "Mark the loan account and its interest category."
        }
        if onDifference == "category", (differenceCategory ?? "").isEmpty {
            return "Choose the category the difference goes to."
        }
        return nil
    }

    func isSame(as other: ScheduleSplit) -> Bool {
        onDifference == other.onDifference && differenceCategory == other.differenceCategory
            && lines.count == other.lines.count
            && zip(lines, other.lines).allSatisfy { $0.isSame(as: $1) }
    }

    var body: [String: JSONValue] {
        [
            "lines": .array(
                lines.map { line in
                    var body: [String: JSONValue] = [
                        "category": .string(line.category ?? ""),
                        "amount": line.amount.map { .string($0.string) } ?? .null,
                        "memo": .text(line.memo),
                    ]
                    if line.takesDifference, onDifference == "line" {
                        body["takes_difference"] = true
                    }
                    if line.fromLoanTerms { body["from_loan_terms"] = true }
                    return .object(body)
                }),
            "on_difference": .string(onDifference),
            "difference_target": onDifference == "ask" ? .null : .text(differenceCategory ?? ""),
        ]
    }
}

extension Values {
    /// "The lines add up to $90.00; the schedule expects about $95.00." The form adds up what is
    /// typed into it, as the web's does; no such figure comes from the server.
    public func total(
        of split: ScheduleSplit, expecting amount: Money?, isEstimated: Bool, currency: String
    ) -> String {
        let sum = split.lines.compactMap(\.amount?.decimal).reduce(Decimal(), +)
        let total = Money(sum.description).map { money($0, currency: currency) } ?? Self.missing
        guard let amount, amount.decimal != sum else { return "The lines add up to \(total)." }
        return "The lines add up to \(total); the schedule expects \(isEstimated ? "about " : "")"
            + "\(money(amount, currency: currency))."
    }
}

extension JSONValue {
    /// The text without the space around it, or null when nothing is left.
    static func text(_ text: String) -> JSONValue {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? .null : .string(text)
    }

    static func day(_ day: LedgerDay?) -> JSONValue { day.map { .string($0.iso) } ?? .null }
    static func money(_ money: Money?) -> JSONValue { money.map { .string($0.string) } ?? .null }
}
