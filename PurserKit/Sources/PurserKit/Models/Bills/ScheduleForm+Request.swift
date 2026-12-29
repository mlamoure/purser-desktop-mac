import Foundation

// What the server gets from the form.

extension ScheduleForm {
    /// The request that saves it.
    public var request: APIRequest {
        var body = shared
        guard let existing else {
            body["once"] = .bool(isOnce)
            body["account"] = .string(account)
            body["payee"] = isTransfer ? .null : .text(payee)
            body["memo"] = .text(memo)
            body["propose"] = false
            return .json("POST", "/schedules", .object(body))
        }
        // An empty text clears it. A transfer's payee is not on the form, so null leaves it alone.
        body["payee"] = isTransfer ? .null : .string(payee.trimmingCharacters(in: Self.space))
        body["memo"] = .string(memo.trimmingCharacters(in: Self.space))
        return .json("PATCH", "/schedules/\(existing.id)", .object(body))
    }

    private static let space = CharacterSet.whitespacesAndNewlines

    private var shared: [String: JSONValue] {
        var body = repeats
        body["dtstart"] = .day(start)
        body["date_type"] = .string(dateType)
        body["autopost_policy"] = entersAutomatically ? "auto_post" : "wait_for_match"
        body["amount_type"] = .string(amountType)
        body["amount"] = .money(amount)
        body["category"] = isTransfer ? .null : .text(target ?? "")
        body["counterparty_account"] = .text(otherAccount ?? "")
        body["estimate_basis"] = amountType == "estimated" ? .string(estimateBasis) : .null
        body["amount_match"] = .string(amountMatch)
        body["within_amount"] = amountMatch == "within" ? .money(withinAmount) : .null
        body["within_percent"] = amountMatch == "within" ? .money(withinPercent) : .null
        body["match_days"] = .number(Decimal(matchDays))
        if existing == nil || payeeMatch != existing?.payeeMatch
            || bankTexts != existing?.bankTexts
        {
            body["payee_match"] = .string(payeeMatch)
            body["payee_match_texts"] = textsBody
        }
        // An edit of something else keeps the lines as they are.
        if !isTransfer, existing == nil || !split.isSame(as: openedSplit) {
            body.merge(split.body) { $1 }
        }
        if let cardPayment {
            body.merge(cardPayment) { $1 }
        } else if card != nil, existing?.paymentAmount != nil {
            // All three turn it off.
            for name in ["payment_amount", "later_estimate", "later_window"] { body[name] = .null }
        }
        return body
    }

    /// A new schedule's rule and end; of an existing one only what the person changed.
    private var repeats: [String: JSONValue] {
        if isOnce { return existing?.isOnce == true ? [:] : ["once": true] }
        let rule = picker.rule
        guard existing != nil else {
            return ["rrule": .string(rule.text), "ends_on": .day(end)]
        }
        var body: [String: JSONValue] = [:]
        if rule != openedRule { body["rrule"] = .string(editedRule.text) }
        if end != openedEnd { body["ends_on"] = .day(end) }
        return body
    }

    /// A custom rule as typed. A picked one keeps the end and the dates the picker does not edit.
    private var editedRule: RepeatRule {
        guard let existing, picker.cadence != .custom else { return picker.rule }
        return picker.rule.keepingExtras(of: existing.rule)
    }

    private var cardPayment: [String: JSONValue]? {
        guard card != nil, let paymentAmount else { return nil }
        var body: [String: JSONValue] = [
            "payment_amount": .string(paymentAmount), "later_estimate": .string(laterEstimate),
        ]
        if laterEstimate != "none" { body["later_window"] = .number(Decimal(laterWindow)) }
        return body
    }

    private var textsBody: JSONValue {
        .array(bankTexts.map { ["text": .string($0.text), "anywhere": .bool($0.anywhere)] })
    }

    /// Asks which recent bank transactions the form as it stands would match. Nil while there is
    /// no rule to compare their dates with.
    public var previewRequest: APIRequest? {
        let rule = picker.rule
        if rule.isEmpty || account.isEmpty { return nil }
        var body: [String: JSONValue] = [
            "account": .string(account), "once": .bool(isOnce), "dtstart": .day(start),
            "payee": isTransfer ? .text(existing?.payee ?? "") : .text(payee),
            "memo": .text(memo), "counterparty_account": .text(otherAccount ?? ""),
            "amount_type": .string(amountType), "amount": .money(amount),
            "estimate_basis": amountType == "estimated" ? .string(estimateBasis) : .null,
            "amount_match": .string(amountMatch),
            "within_amount": tolerance(withinAmount), "within_percent": tolerance(withinPercent),
            "match_days": .number(Decimal(matchDays)), "payee_match": .string(payeeMatch),
            "payee_match_texts": textsBody,
        ]
        if let existing { body["schedule_id"] = .string(existing.id) }
        if !isOnce {
            // As saving would leave it, with the end the form shows.
            let saved = rule == openedRule ? existing?.rule ?? rule : editedRule
            body["rrule"] = .string(saved.ending(on: end).text)
        }
        if let cardPayment { body.merge(cardPayment) { $1 } }
        return .json("POST", "/schedules/match-preview", .object(body))
    }

    private func tolerance(_ value: Money?) -> JSONValue {
        guard amountMatch == "within", let value, !value.isNegative, !value.isZero else {
            return .null
        }
        return .money(value)
    }
}

extension MatchPreview.Row {
    /// "matches", or which of the three criteria differ.
    public var verdict: String {
        let differs = [
            textAgrees ? nil : "bank text", amountAgrees ? nil : "amount",
            dateAgrees ? nil : "date",
        ].compactMap(\.self)
        guard let last = differs.last else { return "matches" }
        if differs.count == 1 { return "\(last) differs" }
        return "\(differs.dropLast().joined(separator: ", ")) and \(last) differ"
    }

    /// What the bank wrote, and its description when that says more.
    public var bankWords: (text: String, more: String?) {
        let payee = payee ?? ""
        let description = description ?? ""
        if payee.isEmpty || description.isEmpty || payee == description {
            let text = payee.isEmpty ? description : payee
            return (text.isEmpty ? "no bank text" : text, nil)
        }
        return (payee, description)
    }
}

extension Values {
    /// What the Amount criterion accepts, in the server's figures. Nil while there is no answer
    /// that says.
    public func accepted(_ form: ScheduleForm, _ preview: MatchPreview?) -> String? {
        if form.amountMatch == "any" { return "The amount above is not compared." }
        guard let preview else { return nil }
        guard preview.expectedAmount != nil else {
            return form.isEstimated
                ? "There is no estimate yet, so the amount is not compared."
                : "Enter the amount above."
        }
        // The last answer was for "Any amount", and the next is on its way.
        guard let low = preview.amountLow, let high = preview.amountHigh else { return nil }
        let lowest = money(low, currency: form.currency)
        if low == high {
            return form.isEstimated
                ? "Matches the estimate only, now \(lowest)" : "Matches only \(lowest)"
        }
        let range = "\(lowest) to \(money(high, currency: form.currency))"
        return form.isEstimated ? "Around the estimate, now \(range)" : "Matches \(range)"
    }

    /// What "automatic" looks for in the bank's text.
    public func lookedFor(_ form: ScheduleForm, _ preview: MatchPreview?) -> String? {
        guard form.payeeMatch == "automatic" else { return nil }
        if let words = form.matchedWords { return "The bank's text has the words \(words)." }
        guard form.isTransfer, let text = preview?.transferText else { return nil }
        return "The bank's text has the name \(text.accountName)"
            + (text.transferWords ? ", or a word such as payment or transfer." : ".")
    }
}
