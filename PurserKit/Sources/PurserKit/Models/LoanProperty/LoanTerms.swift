import Foundation

/// What a loan's contract says: `GET /accounts/{id}/loan-terms`.
public struct LoanTerms: Decodable, Hashable, Sendable {
    public struct Rate: Decodable, Hashable, Sendable, Identifiable {
        public let from: LedgerDay
        /// Percent a year.
        public let rate: String
        public let payment: Money?
        public let note: String?
        public var id: LedgerDay { from }

        enum CodingKeys: String, CodingKey {
            case payment, note
            case from = "effective_on"
            case rate = "annual_rate"
        }
    }

    public struct Adjustable: Decodable, Hashable, Sendable {
        public struct Caps: Decodable, Hashable, Sendable {
            public let first: String?
            public let each: String?
            public let lifetime: String?
        }

        public let index: String?
        public let margin: String?
        public let firstChange: LedgerDay
        public let everyMonths: Int
        public let caps: Caps?
        public let floor: String?

        enum CodingKeys: String, CodingKey {
            case index, margin, caps, floor
            case firstChange = "first_change_on"
            case everyMonths = "every_months"
        }
    }

    public let kind: String
    public let amount: Money
    public let started: LedgerDay
    public let term: Int
    public let firstPayment: LedgerDay
    public let frequency: String
    /// The lender's figure. Nil when Purser works it out: `workedOutPayment`.
    public let payment: Money?
    public let workedOutPayment: Money
    public let interestCategory: String?
    public let method: String
    public let rate: String
    public let interestOnlyUntil: LedgerDay?
    public let balloon: LedgerDay?
    public let adjustable: Adjustable?
    /// The original rate, then each change of it.
    public let rates: [Rate]

    enum CodingKeys: String, CodingKey {
        case kind, adjustable, rates
        case amount = "original_amount"
        case started = "started_on"
        case term = "term_months"
        case firstPayment = "first_payment_on"
        case frequency = "payment_frequency"
        case payment = "required_payment"
        case workedOutPayment = "initial_required_payment"
        case interestCategory = "interest_category_id"
        case method = "interest_method"
        case rate = "annual_rate"
        case interestOnlyUntil = "interest_only_until"
        case balloon = "balloon_on"
    }
}

/// The terms while their sheet changes them. The whole of them is sent, as the web does: the server
/// keeps no part that is left out.
public struct LoanTermsDraft: Hashable, Sendable {
    public private(set) var kind = "other"
    public var amount: Money?
    public var started: LedgerDay
    public var term = ""
    public var firstPayment: LedgerDay?
    public var frequency = "monthly"
    public var payment: Money?
    /// By its number. The server takes an expense category only.
    public var interestCategory: String?
    public private(set) var method = "monthly"
    private var isMethodChosen = false
    public var isAdjustable = false
    /// Percentages as they are typed.
    public var rate = ""

    public var index = ""
    public var margin = ""
    public var firstChange: LedgerDay
    public var everyMonths = ""
    public var firstCap = ""
    public var eachCap = ""
    public var lifetimeCap = ""
    public var floor = ""

    public var interestOnlyUntil: LedgerDay?
    public var balloon: LedgerDay?

    public init(_ terms: LoanTerms?, today: LedgerDay, values: Values) {
        started = terms?.started ?? today
        firstChange = terms?.adjustable?.firstChange ?? today
        guard let terms else { return }
        func percent(_ text: String?) -> String { text.map(values.units) ?? "" }
        kind = terms.kind
        amount = terms.amount
        term = String(terms.term)
        firstPayment = terms.firstPayment
        frequency = terms.frequency
        payment = terms.payment
        interestCategory = terms.interestCategory
        method = terms.method
        isMethodChosen = true
        rate = percent(terms.rate)
        interestOnlyUntil = terms.interestOnlyUntil
        balloon = terms.balloon
        guard let adjustable = terms.adjustable else { return }
        isAdjustable = true
        index = adjustable.index ?? ""
        margin = percent(adjustable.margin)
        everyMonths = String(adjustable.everyMonths)
        firstCap = percent(adjustable.caps?.first)
        eachCap = percent(adjustable.caps?.each)
        lifetimeCap = percent(adjustable.caps?.lifetime)
        floor = percent(adjustable.floor)
    }

    /// The usual method for the kind, until the person chooses one.
    public mutating func choose(kind: String) {
        self.kind = kind
        guard !isMethodChosen else { return }
        method = ["auto", "student", "personal"].contains(kind) ? "daily_simple" : "monthly"
    }

    public mutating func choose(method: String) {
        self.method = method
        isMethodChosen = true
    }

    // MARK: Sending

    /// The first thing that keeps it from being saved, by the field's name. The server knows the
    /// rest, and says it.
    public func problem(_ values: Values) -> (field: String, message: String)? {
        guard amount != nil else { return ("amount", ValueRecord.amountProblem(values)) }
        guard Self.months(term) != nil else { return ("term", Self.monthsProblem) }
        if values.typedPercentage(rate) == nil { return ("rate", LoanRateDraft.problem(values)) }
        guard isAdjustable else { return nil }
        guard Self.months(everyMonths) != nil else { return ("everyMonths", Self.monthsProblem) }
        let percentages = [
            ("margin", margin), ("caps", firstCap), ("caps", eachCap), ("caps", lifetimeCap),
            ("margin", floor),
        ]
        for (field, text) in percentages
        where !text.trimmedText.isEmpty && values.typedPercentage(text) == nil {
            return (field, LoanRateDraft.problem(values))
        }
        return nil
    }

    private static let monthsProblem = "Enter a number of months, such as 360."

    private static func months(_ text: String) -> Int? {
        let text = text.trimmedText
        guard (1...4).contains(text.count), text.allSatisfy({ $0.isASCII && $0.isNumber }),
            let months = Int(text), months > 0
        else { return nil }
        return months
    }

    func body(_ values: Values) -> JSONValue {
        func number(_ text: String) -> JSONValue {
            values.typedPercentage(text).map { .string($0.string) } ?? .null
        }
        func day(_ day: LedgerDay?) -> JSONValue { day.map { .string($0.iso) } ?? .null }
        func count(_ text: String) -> JSONValue {
            Self.months(text).map { .number(Decimal($0)) } ?? .null
        }
        var body: [String: JSONValue] = [
            "kind": .string(kind), "original_amount": .string(amount?.string ?? "0"),
            "started_on": .string(started.iso), "term_months": count(term),
            "payment_frequency": .string(frequency),
            "required_payment": payment.map { .string($0.string) } ?? .null,
            "interest_category_id": interestCategory.map { .string($0) } ?? .null,
            "interest_method": .string(method), "annual_rate": number(rate),
            "interest_only_until": day(interestOnlyUntil), "balloon_on": day(balloon),
            "adjustable": .null,
        ]
        // Left out, the server takes the day a period after the start.
        if let firstPayment { body["first_payment_on"] = .string(firstPayment.iso) }
        if isAdjustable {
            body["adjustable"] = [
                "index": index.trimmedText.isEmpty ? .null : .string(index.trimmedText),
                "margin": number(margin), "first_change_on": .string(firstChange.iso),
                "every_months": count(everyMonths),
                "caps": [
                    "first": number(firstCap), "each": number(eachCap),
                    "lifetime": number(lifetimeCap),
                ],
                "floor": number(floor),
            ]
        }
        return .object(body)
    }
}

/// A change of a loan's rate while it is typed.
public struct LoanRateDraft: Hashable, Sendable {
    static func problem(_ values: Values) -> String {
        "Enter a rate such as \(values.exampleRate)."
    }

    public var from: LedgerDay
    public var rate = ""
    /// The lender's new payment. Empty lets Purser work it out.
    public var payment: Money?
    public var note = ""
    /// One that is there already keeps its day: the server knows a change by it.
    public let isNew: Bool

    public init(today: LedgerDay) {
        from = today
        isNew = true
    }

    public init(_ rate: LoanTerms.Rate, values: Values) {
        from = rate.from
        self.rate = values.units(rate.rate)
        payment = rate.payment
        note = rate.note ?? ""
        isNew = false
    }

    public func problem(_ values: Values) -> (field: String, message: String)? {
        values.typedPercentage(rate) == nil ? ("newRate", Self.problem(values)) : nil
    }

    func body(_ values: Values) -> JSONValue {
        [
            "effective_on": .string(from.iso),
            "annual_rate": .string(values.typedPercentage(rate)?.string ?? ""),
            "payment": payment.map { .string($0.string) } ?? .null,
            "note": note.trimmedText.isEmpty ? .null : .string(note.trimmedText),
        ]
    }
}
