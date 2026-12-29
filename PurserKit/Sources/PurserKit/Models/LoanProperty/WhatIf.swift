import Foundation

/// What a person tries on top of the schedule. Nothing of it is saved.
public struct WhatIf: Hashable, Sendable {
    /// As typed, as is the rest: a half-typed amount is no question yet.
    public var extra = ""
    public var onceAmount = ""
    public var onceOn: LedgerDay?
    public var recasts = false
    /// Of an adjustable loan only.
    public var rate = ""

    public init() {}

    public var isEmpty: Bool { self == WhatIf() }

    /// Recasting is about the one-time payment, so it needs one.
    public var canRecast: Bool { !onceAmount.trimmedText.isEmpty && onceOn != nil }

    /// A field that holds something that is no number, by its name.
    public func problem(in field: WritableKeyPath<WhatIf, String>, _ values: Values) -> String? {
        let text = self[keyPath: field]
        guard !text.trimmedText.isEmpty else { return nil }
        if field == \.rate {
            return values.typedPercentage(text) == nil ? LoanRateDraft.problem(values) : nil
        }
        return values.typedAmount(text) == nil ? ValueRecord.amountProblem(values) : nil
    }

    /// What the server is asked, or nil when nothing is asked.
    func query(isAdjustable: Bool, _ values: Values) -> [(String, String)]? {
        func number(_ text: String) -> String? { values.typedAmount(text)?.string }
        var query: [(String, String)] = []
        if let extra = number(extra) { query.append(("extra", extra)) }
        if let amount = number(onceAmount), let onceOn {
            query += [
                ("once_amount", amount), ("once_on", onceOn.iso),
                ("recast", recasts ? "true" : "false"),
            ]
        }
        if isAdjustable, let rate = values.typedPercentage(rate) {
            query.append(("rate", rate.string))
        }
        return query.isEmpty ? nil : query
    }
}

extension Values {
    /// An amount of a loan as a person typed it, in the region's way of writing it.
    func typedAmount(_ text: String) -> Money? { amount(text, currency: "USD") }
}
