import Foundation
import Testing

@testable import PurserKit

/// The words and requests of `AssetPanel.test.tsx`.
@MainActor @Suite struct PropertyWordsTests {
    private let values = LoanSamples.values
    private let today = LoanSamples.today

    private func property(
        _ asset: [String: JSONValue] = [:], _ more: [String: JSONValue] = [:]
    ) throws -> PropertyAccount {
        let known: JSONValue = [
            "kind": "house", "acquired_on": "2021-07-01", "description": "Corner plot",
            "revalue_after_days": 180, "last_valued": "2026-12-01", "stale": false,
            "money_put_in": "425000.0000", "gain": "37500.0000",
        ]
        return try JSONValue.object([
            "id": "home", "name": "Home", "currency": "USD", "balance": "462500.0000",
            "closed_at": nil, "asset": known.with(asset), "equity": "177795.6500",
            "secured_loan_ids": ["loan"],
        ]).with(more).decode(PropertyAccount.self)
    }

    @Test func whatItIs() throws {
        #expect(
            try property().facts(values) == [
                "House · acquired Jul 1, 2021", "Corner plot",
                "Value last stated Dec 1, 2026 · reminder after 180 days",
                "Money put in $425,000.00 · Gain +$37,500.00",
            ])
        #expect(
            try property().equityLine(values)
                == "Equity $177,795.65 (value less the loan it secures)")
        let bare = try property(
            [
                "acquired_on": nil, "description": nil, "last_valued": nil,
                "revalue_after_days": nil, "gain": "-12.5",
            ], ["secured_loan_ids": []])
        #expect(
            bare.facts(values) == [
                "House", "No value recorded yet", "Money put in $425,000.00 · Loss -$12.50",
            ])
        #expect(bare.equityLine(values) == nil && bare.staleWarning(values) == nil)
        #expect(
            try property([:], ["secured_loan_ids": ["a", "b"]]).equityLine(values)?
                .hasSuffix("(value less the loans it secures)") == true)
    }

    @Test func anOldValueIsSaid() async throws {
        let car = try await LoanSamples.read(
            "/accounts/\(LoanSamples.number(of: "Example Car"))", as: PropertyAccount.self)
        #expect(
            car.staleWarning(values) == "This value is older than 90 days. Record a new one.")
        #expect(car.facts(values).first == "Car · acquired May 12, 2023")
    }

    // MARK: Values

    @Test func aValueIsRecorded() throws {
        var record = ValueRecord(today: today)
        #expect(record.problem(values)?.field == "amount")
        #expect(
            record.problem(PurserKitTests.values("de_DE"))?.message
                == "Enter an amount such as 1234,50.")
        record.amount = Money("-1")
        #expect(record.problem(values) != nil)
        record.amount = Money("1.23456")
        #expect(record.problem(values) != nil)
        record.amount = Money("0")
        #expect(record.problem(values) == nil)
        record.amount = Money("470000")
        record.source = " Appraisal "
        #expect(
            record.body == [
                "as_of": "2026-12-26", "statement_balance": "470000", "basis": "posted",
                "component": "balance", "dry_run": false, "note": "Appraisal",
            ])
        func answer(_ adjustment: String) throws -> ValueRecord.Answer {
            try JSONValue.object(["as_of": "2026-12-26", "adjustment": .string(adjustment)])
                .decode(ValueRecord.Answer.self)
        }
        #expect(
            try answer("7500.0000").result(isLoan: false, currency: "USD", values)
                == "Value set: a change of +$7,500.00 on Dec 26, 2026.")
        #expect(
            try answer("0").result(isLoan: true, currency: "USD", values)
                == "The balance already matched; nothing was posted.")
    }

    @Test func aChangeIsRecorded() throws {
        var change = ValueChange(today: today)
        change.amount = Money("0")
        #expect(change.problem(values)?.field == "amount")
        change.amount = Money("-120.5")
        #expect(change.problem(values) == nil)
        #expect(
            change.body == [
                "as_of": "2026-12-26", "amount": "-120.5", "kind": "revaluation",
            ])
        let answer = try JSONValue.object(["balance": "465000.0000"]).decode(
            ValueChange.Answer.self)
        #expect(
            answer.result(isLoan: false, currency: "USD", values)
                == "Recorded. Value now $465,000.00.")
    }

    @Test func detailsAreSentWhole() throws {
        var details = PropertyDetails(try property().asset)
        #expect(details.reminder == "180")
        details.reminder = ""
        details.description = "  "
        details.acquired = nil
        #expect(
            details.body == [
                "asset_kind": "house", "acquired_on": nil, "asset_description": nil,
                "revalue_after_days": nil,
            ])
        details.reminder = "soon"
        #expect(details.problem?.field == "reminder")
        details.reminder = "35"
        #expect(details.problem == nil && details.body["revalue_after_days"] == 35)
    }

    // MARK: Disposal

    private func answer(_ gain: String, left: String = "462500.0000") throws -> Disposal.Answer {
        try JSONValue.object([
            "as_of": "2026-12-26", "value_before": .string(left),
            "closing_change": "-462500.0000", "gain": .string(gain),
        ]).decode(Disposal.Answer.self)
    }

    @Test func whatADisposalDoes() throws {
        let whole = try answer("-425000.0000").preview(
            balance: Money("462500.0000"), currency: "USD", values)
        #expect(
            whole.lines == [
                "Left on the asset on Dec 26, 2026: $462,500.00, posted as a change in value of "
                    + "-$462,500.00.", "Total loss: -$425,000.00",
            ])
        #expect(
            whole.warning == "No proceeds are recorded, so its whole value is written off.")
        let sold = try answer("12000", left: "100").preview(
            balance: Money("462500"), currency: "USD", values)
        #expect(sold.lines[1] == "Total gain: +$12,000.00" && sold.warning == nil)
        #expect(
            try answer("12000").result(currency: "USD", values)
                == "Closed on Dec 26, 2026. Total gain: +$12,000.00.")
    }
}
