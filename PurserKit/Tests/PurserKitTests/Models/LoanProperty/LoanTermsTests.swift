import Foundation
import Testing

@testable import PurserKit

/// The terms' sheet, as `LoanTermsForm.test.tsx` has it.
@MainActor @Suite struct LoanTermsTests {
    private let values = LoanSamples.values
    private let today = LoanSamples.today

    private func recorded(_ loan: String) async throws -> LoanTerms {
        try await LoanSamples.read("/accounts/\(loan)/loan-terms", as: LoanTerms.self)
    }

    @Test func whatIsReadIsSentBackAsItWas() async throws {
        let terms = try await recorded(LoanSamples.mortgage)
        #expect(terms.payment == nil && terms.workedOutPayment == Money("1479.70"))
        let draft = LoanTermsDraft(terms, today: today, values: values)
        #expect(draft.rate == "3.25" && draft.term == "360" && draft.payment == nil)
        #expect(draft.problem(values) == nil)
        let body = draft.body(values)
        #expect(body["required_payment"] == .null && body["adjustable"] == .null)
        #expect(body["annual_rate"] == "3.25" && body["term_months"] == 360)
        #expect(body["started_on"] == "2021-07-01" && body["first_payment_on"] == "2021-08-01")
        #expect(
            body["interest_category_id"]?.stringValue == terms.interestCategory
                && terms.interestCategory != nil)
    }

    @Test func anAdjustableLoanKeepsItsSettings() async throws {
        let terms = try await recorded(LoanSamples.number(of: "Example Credit Line"))
        let draft = LoanTermsDraft(terms, today: today, values: values)
        #expect(draft.isAdjustable && draft.balloon == LoanSamples.day("2032-02-01"))
        let settings = try #require(draft.body(values)["adjustable"])
        let adjustable = try #require(terms.adjustable)
        #expect(settings["first_change_on"]?.stringValue == adjustable.firstChange.iso)
        #expect(settings["every_months"] == .number(Decimal(adjustable.everyMonths)))
        #expect(
            settings["caps"]?["lifetime"]?.stringValue.flatMap { Money($0) }
                == adjustable.caps?.lifetime.flatMap { Money($0) })
        // The original rate is one of its rates, and the first of them.
        #expect(terms.rates.first?.from == terms.started)
        #expect(terms.rates.count == 2)
    }

    @Test func theKindChoosesTheMethodUntilThePersonDoes() {
        var draft = LoanTermsDraft(nil, today: today, values: values)
        #expect(draft.kind == "other" && draft.method == "monthly")
        draft.choose(kind: "auto")
        #expect(draft.method == "daily_simple")
        draft.choose(kind: "mortgage")
        #expect(draft.method == "monthly")
        draft.choose(method: "daily_simple")
        draft.choose(kind: "heloc")
        #expect(draft.method == "daily_simple")
    }

    @Test func newTermsAreStringsAndCounts() {
        var draft = LoanTermsDraft(nil, today: today, values: values)
        draft.choose(kind: "student")
        draft.amount = Money("25000.1234")
        draft.term = " 120 "
        draft.rate = "5.125%"
        #expect(
            draft.body(values) == [
                "kind": "student", "original_amount": "25000.1234", "started_on": "2026-12-26",
                "term_months": 120, "payment_frequency": "monthly", "required_payment": nil,
                "interest_category_id": nil, "interest_method": "daily_simple",
                "annual_rate": "5.125", "interest_only_until": nil, "balloon_on": nil,
                "adjustable": nil,
            ])
    }

    @Test func whatIsMissingIsSaidByItsField() {
        var draft = LoanTermsDraft(nil, today: today, values: values)
        #expect(draft.problem(values)?.field == "amount")
        draft.amount = Money("1000")
        #expect(draft.problem(values)?.field == "term")
        for term in ["0", "12.5", "ten", "12345"] {
            draft.term = term
            #expect(draft.problem(values)?.field == "term", "\(term)")
        }
        draft.term = "48"
        #expect(draft.problem(values)?.field == "rate")
        draft.rate = "0"
        #expect(draft.problem(values) == nil)
        draft.isAdjustable = true
        #expect(draft.problem(values)?.field == "everyMonths")
        draft.everyMonths = "12"
        #expect(draft.problem(values) == nil)
        draft.eachCap = "two"
        #expect(draft.problem(values)?.field == "caps")
        // Out of sight, it is not sent and stops nothing.
        draft.isAdjustable = false
        #expect(draft.problem(values) == nil && draft.body(values)["adjustable"] == .null)
    }

    /// `6.375` where a comma stands before the decimals is a slip, and never 6375 percent.
    @Test func aPercentageIsReadAsTheRegionWritesIt() {
        for (region, right, wrong) in [
            ("de_DE", "0,875", "0.875"), ("de_DE", "1,875", "1.875"), ("en_US", "0.875", "0,875"),
            ("en_US", "1.875", "1,875"), ("en_IN", "1.875", "1,875"),
        ] {
            let values = PurserKitTests.values(region)
            var draft = LoanTermsDraft(nil, today: today, values: values)
            draft.amount = Money("1000")
            (draft.term, draft.everyMonths, draft.isAdjustable) = ("48", "12", true)
            draft.rate = right
            let fields: [(String, WritableKeyPath<LoanTermsDraft, String>)] = [
                ("rate", \.rate), ("margin", \.margin), ("caps", \.firstCap),
                ("caps", \.eachCap), ("caps", \.lifetimeCap), ("margin", \.floor),
            ]
            let example = region == "de_DE" ? "6,375" : "6.375"
            for (field, path) in fields {
                draft[keyPath: path] = right
                #expect(draft.problem(values) == nil, "\(field) \(right) in \(region)")
                draft[keyPath: path] = wrong
                #expect(draft.problem(values)?.field == field, "\(wrong) in \(region)")
                #expect(draft.problem(values)?.message == "Enter a rate such as \(example).")
                draft[keyPath: path] = right
            }
            let sent = right.replacing(",", with: ".")
            #expect(draft.body(values)["annual_rate"]?.stringValue == sent)
            #expect(draft.body(values)["adjustable"]?["margin"]?.stringValue == sent)
            var whatIf = WhatIf()
            whatIf.rate = wrong
            #expect(whatIf.problem(in: \.rate, values) == "Enter a rate such as \(example).")
            #expect(whatIf.query(isAdjustable: true, values) == nil)
        }
        var whatIf = WhatIf()
        whatIf.extra = "0.875"
        #expect(
            whatIf.problem(in: \.extra, PurserKitTests.values("de_DE"))
                == "Enter an amount such as 1234,50.")
    }

    @Test func aRateChangeWithTheWrongSeparator() {
        for (region, right, wrong, example) in [
            ("de_DE", "8,750", "8.750", "6,375"), ("en_US", "8.750", "8,750", "6.375"),
        ] {
            let values = PurserKitTests.values(region)
            var rate = LoanRateDraft(today: today)
            rate.rate = wrong
            #expect(rate.problem(values)?.field == "newRate")
            #expect(rate.problem(values)?.message == "Enter a rate such as \(example).")
            rate.rate = right
            #expect(rate.problem(values) == nil)
            #expect(rate.body(values)["annual_rate"] == "8.750")
        }
    }

    @Test func aRateChange() throws {
        var rate = LoanRateDraft(today: today)
        #expect(rate.isNew && rate.problem(values)?.field == "newRate")
        rate.rate = "8.750"
        rate.note = " Second change "
        #expect(rate.problem(values) == nil)
        #expect(
            rate.body(values) == [
                "effective_on": "2026-12-26", "annual_rate": "8.750", "payment": nil,
                "note": "Second change",
            ])
        let known: JSONValue = [
            "effective_on": "2025-02-01", "annual_rate": "8.0000", "payment": "359.1400",
            "note": nil,
        ]
        let edited = LoanRateDraft(try known.decode(LoanTerms.Rate.self), values: values)
        #expect(!edited.isNew && edited.rate == "8" && edited.note.isEmpty)
        #expect(edited.body(values)["effective_on"] == "2025-02-01")
    }
}
