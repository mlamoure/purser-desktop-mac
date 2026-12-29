import Foundation
import Testing

@testable import PurserKit

/// What a chip's popover shows. Ported from the Linux client's `tests/register.rs`.
struct RecommendationTests {
    private func decode<T: Decodable>(_ value: JSONValue, as type: T.Type = T.self) throws -> T {
        try Coding.decoder.decode(T.self, from: Coding.encoder.encode(value))
    }

    private func match(_ changes: [String: JSONValue]) throws -> Recommendation {
        let match: JSONValue = [
            "id": "m1", "expected_id": "e1", "posted_id": "t1",
            "schedule_name": "Contoso Payroll", "expected_date": "2026-12-11",
            "expected_row_amount": "2000.0000", "variance": "50.0000", "recorded_lines": [],
            "asks_first": false,
        ]
        return .match(try decode(match.with(changes)))
    }

    private func card(_ recommendation: Recommendation, amount: String) throws
        -> RecommendationCard
    {
        RecommendationCard(
            recommendation, of: try sampleRow(["amount": .string(amount)]), in: sampleContext())
    }

    @Test func aMatchPutsTheDifferenceOnItsLine() throws {
        let card = try card(
            try match([
                "recorded_lines": [
                    [
                        "target": "income.salary", "amount": "2550.0000",
                        "difference": "50.0000", "scheduled_amount": "2500.0000",
                    ],
                    ["target": "expenses.taxes", "amount": "-500.0000"],
                ]
            ]), amount: "2050.0000")
        #expect(card.subtitle == "Contoso Payroll · scheduled Dec 11")
        #expect(card.figures.map(\.label) == ["Scheduled", "This deposit", "Difference"])
        #expect(card.figures.map(\.value) == ["+$2,000.00", "+$2,050.00", "+$50.00"])
        #expect(card.linesTitle == "Recorded as" && !card.asksFirst && card.left == nil)
        #expect(card.totalLabel == "Total · this deposit")
        let changed = try #require(card.lines?.groups.first?.lines.first)
        #expect(changed.change?.difference == Money("50"))
        #expect(changed.change?.scheduled == Money("2500") && changed.share == nil)
    }

    @Test func aScheduleThatAsksSaysSoAndWhatIsLeft() throws {
        let card = try card(
            try match([
                "asks_first": true,
                "recorded_lines": [
                    ["target": "income.salary", "amount": "2500.0000"],
                    ["target": "expenses.taxes", "amount": "-500.0000"],
                ],
            ]), amount: "2050.0000")
        #expect(card.asksFirst && card.left == Money("50"))
        #expect(card.spoken(in: sampleContext()).contains("asks you first"))
    }

    @Test func anEntryOfOneCategoryIsNamedByItsPayee() throws {
        let card = try card(
            try match([
                "schedule_name": nil, "expected_payee": "Fourth Coffee",
                "expected_row_amount": "-4.5000", "variance": "0.0000",
                "recorded_category": "expenses.dining",
            ]), amount: "-4.5000")
        #expect(card.subtitle == "Fourth Coffee · Dec 11")
        #expect(card.figures.map(\.label) == ["Expected", "This payment", "Category"])
        #expect(card.figures.last?.value == "Dining")
        #expect(card.lines == nil && card.totalLabel == nil)
    }

    @Test func aTransferIsSeenFromItsRow() throws {
        let pair: TransferPair = try decode([
            "outgoing_id": "t1", "incoming_id": "t2", "amount": "40.0000", "date_gap_days": 1,
            "outgoing_account_name": "Everyday Checking",
            "incoming_account_name": "Rainy Day Savings", "incoming_date": "2026-12-11",
            "outgoing_date": "2026-12-10", "incoming_description": "ONLINE TRANSFER",
        ])
        let card = try card(.transfer(pair), amount: "-40.0000")
        #expect(card.subtitle == "A transfer to Rainy Day Savings")
        #expect(card.figures.map(\.value) == ["Dec 11", "ONLINE TRANSFER", "+$40.00"])
        #expect(pair.otherSide(from: "t2").subject == "A transfer from Everyday Checking")
        #expect(pair.otherSide(from: "t2").amount == Money("-40"))
    }

    @Test func aRecommendedSplitSaysWhereItsLinesComeFrom() throws {
        let split: JSONValue = [
            "id": "c1", "copied_from_date": "2026-11-19", "copied_from_amount": "-90.0000",
            "payee": "Contoso Coffee",
            "lines": [
                ["target": "expenses.dining", "amount": "-60.0000"],
                ["target": "expenses.taxes", "amount": "-40.0000"],
            ],
        ]
        let copied = try card(.split(try decode(split)), amount: "-100.0000")
        #expect(
            copied.subtitle == "Copied from your Nov 19 split of Contoso Coffee ($90.00)"
                || copied.subtitle == "Copied from your Nov 19 split of Contoso Coffee (-$90.00)")
        #expect(copied.lines?.groups.first?.lines.map(\.share) == [60, 40])
        let scheduled = try card(
            .split(try decode(split.with(["schedule": "Contoso Payroll"]))), amount: "-100.0000")
        #expect(scheduled.subtitle == "Copied from the schedule Contoso Payroll")
    }

    @Test func aRejectedPairGoesThroughItsCardWhenItHasOne() throws {
        let pair: JSONValue = [
            "outgoing_id": "t1", "incoming_id": "t2", "amount": "40.0000", "date_gap_days": 1,
        ]
        let plain = RegisterWrites.reject(try decode(pair, as: TransferPair.self))
        #expect(plain.path == "/matching/transfer-candidates/reject")
        #expect(plain.sent == ["outgoing_id": "t1", "incoming_id": "t2"])
        let carded = RegisterWrites.reject(
            try decode(pair.with(["suggestion_id": "c1"]), as: TransferPair.self))
        #expect(carded.path == "/suggestions/c1/decide")
        #expect(carded.sent == ["decision": "reject", "reject_scope": "exact"])
    }

    @Test func earlierPairsAreConfirmedOnlyWhenTheyWereAskedFor() {
        var options = LinkOptions(makesRule: true, linksEarlier: false, earlierCount: 5)
        func sent() -> JSONValue {
            RegisterWrites.link(outgoing: "a", incoming: "b", options).sent
        }
        #expect(sent()["confirm_links"] == nil && sent()["create_rule"] == true)
        options.linksEarlier = true
        #expect(sent()["confirm_links"] == 5 && sent()["link_earlier"] == true)
        options.makesRule = false
        #expect(sent()["link_earlier"] == nil && sent()["create_rule"] == false)
    }

    @Test func theModelsAnswerIsASentence() throws {
        func words(_ answer: JSONValue, _ values: Values = sampleValues) throws -> String {
            try decode(answer, as: ModelAnswer.self).words(
                sampleContext().names, moneyIn: false, values: values)
        }
        let sure: JSONValue = [
            "outcome": "unchanged", "category": "expenses.dining",
            "confidence": .number(Decimal(string: "0.87")!),
        ]
        #expect(plain(try words(sure, values("de_DE"))).contains("(87 % sure)"))
        #expect(
            try words([
                "outcome": "changed", "new_category": "expenses.dining",
                "old_category": "expenses.taxes", "confidence": .number(Decimal(string: "0.87")!),
            ]) == "AI chose Dining (87% sure). It was Taxes.")
        #expect(
            try words([
                "outcome": "below_confidence", "suggested_category": "expenses.dining",
                "confidence": .number(Decimal(string: "0.415")!),
                "threshold": .number(Decimal(string: "0.8")!),
            ]) == "AI suggested Dining but was 42% sure and needs 80%. Nothing changed.")
        #expect(
            try words(["outcome": "not_asked"]) == "Not asked: the provider failed.")
    }
}
