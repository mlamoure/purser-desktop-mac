import Foundation

/// What an occurrence's row says, as shown and as heard.
public struct OccurrenceWords: Hashable, Sendable {
    public let date: String
    /// "slot Dec 18, 2026" where the date is another one than the rule's.
    public let slot: String?
    public let amount: String
    public let spokenAmount: String
    public let isEstimated: Bool
    /// "Entered" or "Overdue".
    public let state: String?
    /// Where the amount comes from, when that is worth saying.
    public let basis: String?
    /// The statement's balance, for the help tag on `basis`.
    public let basisDetail: String?
    /// "Estimate · amount estimated".
    public let certainty: String?

    /// `isOtherSide`: the row is under the transfer's other account.
    public init(
        _ occurrence: Occurrence, currency: String, isOtherSide: Bool = false, values: Values
    ) {
        date = values.day(occurrence.date)
        slot = occurrence.slot.flatMap {
            $0 == occurrence.date ? nil : "slot \(values.day($0))"
        }
        let money = isOtherSide ? occurrence.amount?.negated : occurrence.amount
        isEstimated =
            occurrence.isExpected && occurrence.certainty?.isAmountEstimated == true
        amount =
            isEstimated
            ? values.estimate(money, currency: currency) : values.money(money, currency: currency)
        spokenAmount = values.spokenMoney(money, currency: currency, estimated: isEstimated)
        state =
            occurrence.status == "pending" ? "Entered" : occurrence.isOverdue ? "Overdue" : nil
        basis = Self.basis(occurrence, values)
        basisDetail =
            occurrence.basis == "statement"
            ? occurrence.statementBalance.map {
                "Statement balance \(values.money($0, currency: currency))"
            } : nil
        certainty = occurrence.certainty.map(values.certainty)
    }

    private static func basis(_ occurrence: Occurrence, _ values: Values) -> String? {
        switch occurrence.basis {
        case "statement":
            occurrence.statementDate.map { "statement · closed \(values.day($0))" } ?? "statement"
        case _ where occurrence.isPinned: "pinned"
        case "cycle_projection": "projected statement"
        case "counterparty_balance", "statement_close", "cycle_to_date", "statement_average",
            "same_cycle_last_year":
            values.choice(.amountBasis, occurrence.basis)
        default: nil
        }
    }

    /// The sentence VoiceOver reads: "Dec 18, 2026, estimated minus $95.00, overdue".
    public var spoken: String {
        [date, spokenAmount, slot, state?.lowercased(), basis, basisDetail, certainty]
            .compactMap(\.self).joined(separator: ", ")
    }
}

extension Values {
    /// "Estimate · amount estimated · date estimated".
    public func certainty(_ certainty: Certainty) -> String {
        var words = [choice(.certainty, certainty.status)]
        if certainty.isAmountEstimated { words.append("amount estimated") }
        if certainty.isDateEstimated { words.append("date estimated") }
        return words.joined(separator: " · ")
    }

    /// What the certainty rests on, a sentence or two for each part. `isOtherSide`: the row is under
    /// the transfer's other account, and the amounts read as they do there.
    public func details(
        _ certainty: Certainty, currency: String, isOtherSide: Bool = false
    ) -> [String] {
        func money(_ amount: Money?, sign: SignStyle = .automatic) -> String {
            self.money(isOtherSide ? amount?.negated : amount, currency: currency, sign: sign)
        }
        var lines = [
            dimension("Amount", certainty.amount, money: { money($0) }),
            dimension("Date", certainty.date, money: { money($0) }),
        ]
        if let original = certainty.original {
            lines.append(
                "\(original.isBackfilled ? "First retained snapshot" : "Original estimate"): "
                    + "\(money(original.amount)) on \(day(original.date)) · "
                    + "\(source(original.amountBasis)) · captured \(dayOrMoment(original.asOf))")
            if let window = original.window {
                let from = window.from.map { day($0) } ?? "none"
                let to = window.to.map { day($0) } ?? "none"
                lines.append(
                    "Observation window: \(from) to \(to) ("
                        + "\(count(window.count ?? 0, "observation", "observations"))).")
            }
        }
        if let actual = certainty.actual {
            var line =
                "Linked \(actual.status) transaction: "
                + "\(money(actual.amount)) on \(day(actual.date))."
            if let variance = actual.variance {
                let change = money(variance.amount, sign: .always)
                line +=
                    " Difference from original: \(change); "
                    + "\(count(variance.days, "day", "days")) (positive means later)."
            }
            lines.append(line)
        }
        if certainty.status == "pending_review" {
            lines.append(
                "This is a proposed match, not confirmation. Its bank movement already "
                    + "contributes to the forecast where applicable.")
        }
        return lines
    }

    private func dimension(
        _ name: String, _ part: Certainty.Dimension, money: (Money?) -> String
    ) -> String {
        let asOf = part.asOf.map(dayOrMoment) ?? "not recorded"
        var sentences = ["\(name): \(part.state) · \(source(part.source)) · as of \(asOf)."]
        if let note = part.note, !note.isEmpty { sentences.append(note) }
        if name == "Amount", let value = part.evidenceValue.flatMap({ Money($0) }) {
            sentences.append(
                "Evidence was recorded against \(money(value)); the current "
                    + "value is estimated.")
        }
        return sentences.joined(separator: " ")
    }

    /// Where an amount or a date comes from. The web shows the server's code here.
    private func source(_ code: String) -> String {
        switch code {
        case "recurrence_rule": "the schedule's repeat rule"
        case "fixed": "the schedule's fixed amount"
        case "statement_cycle": "the card's statement cycle"
        case "account_leg_removed": "the entry no longer has this account"
        default: choice(.amountBasis, code).lowercasedFirst
        }
    }

    private func dayOrMoment(_ text: String) -> String {
        if let day = LedgerDay(text) { return self.day(day) }
        return (try? Timestamps().decode(text)).map { time($0) } ?? text
    }
}

extension String {
    fileprivate var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
