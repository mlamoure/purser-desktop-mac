import Foundation
import Testing

@testable import PurserKit

/// The web's `lib/categorize.ts`.
@Suite struct CategoryAskTests {
    private let names = PathNames([
        (path: "expenses.dining", name: "Dining"), (path: "expenses.food", name: "Groceries"),
    ])

    private func sure(_ share: String) -> JSONValue { .number(Decimal(string: share)!) }

    private func say(
        _ outcome: String, _ changes: [String: JSONValue] = [:], _ region: String = "en_US"
    )
        throws -> String
    {
        let answer: JSONValue = ["transaction_id": "t", "outcome": .string(outcome)]
        return try Coding.decoder.decode(
            CategoryAnswer.self, from: Coding.encoder.encode(answer.with(changes))
        ).words(names, moneyIn: false, values: values(region))
    }

    @Test func howSureItIsReadsAsTheRegionWritesIt() throws {
        let said = try say(
            "below_confidence", ["confidence": sure("0.4"), "threshold": sure("0.8")], "de_DE")
        #expect(plain(said).contains("40 % sure and needs 80 %"))
    }

    @Test func eachOutcomeIsASentence() throws {
        #expect(
            try say(
                "changed",
                [
                    "new_category": "expenses.food", "old_category": "expenses.dining",
                    "confidence": sure("0.915"),
                ]) == "AI chose Groceries (92% sure). It was Dining.")
        #expect(
            try say("unchanged", ["category": "expenses.food"])
                == "AI agrees with Groceries. Nothing changed.")
        #expect(
            try say("transfer") == "AI identified a possible transfer. Category unchanged.")
        #expect(
            try say(
                "below_confidence",
                [
                    "suggested_category": "expenses.food", "confidence": sure("0.4"),
                    "threshold": sure("0.8"),
                ])
                == "AI suggested Groceries but was 40% sure and needs 80%. Nothing changed.")
        #expect(
            try say("below_confidence", ["suggested_category": "expenses.food"])
                == "AI suggested Groceries but was not sure. Nothing changed.")
        #expect(try say("no_answer") == "AI gave no usable answer. Nothing changed.")
        #expect(
            try say("refused", ["suggested_category": "expenses.food", "reason": "closed."])
                == "AI suggested Groceries, which this transaction cannot take: closed. "
                + "Nothing changed.")
        #expect(
            try say("skipped") == "Not sent to the AI: it does not apply to this transaction.")
        #expect(try say("not_asked") == "Not asked: the provider failed.")
        #expect(try say("put_aside") == "Put aside")
    }

    @Test func aCallIsASentence() throws {
        func summary(_ asked: Int, _ counts: JSONValue, _ error: JSONValue = nil) throws -> String {
            let result: JSONValue = [
                "asked": .number(Decimal(asked)), "counts": counts, "results": [],
                "provider_error": error,
            ]
            return try Coding.decoder.decode(
                CategoryAskResult.self, from: Coding.encoder.encode(result)
            ).summary
        }
        #expect(
            try summary(3, ["below_confidence": 1, "changed": 2, "skipped": 0])
                == "Asked the AI about 3 transactions: 2 changed, 1 not sure enough.")
        #expect(
            try summary(1, [:], "429")
                == "Asked the AI about 1 transaction. The provider failed (429).")
    }

    @Test @MainActor func asksOnlyTheFirstHundred() throws {
        let request = CategoryAsker.request((0..<130).map { "t\($0)" })
        guard case .json(let body) = request.body else { throw PurserError.unreadable("no body") }
        #expect(body["transaction_ids"]?.elements.count == 100 && body["dry_run"] == false)
    }

    @Test @MainActor func aLargerSelectionIsToldSo() {
        #expect(CategoryAsker.limit(of: 100) == nil)
        #expect(
            CategoryAsker.limit(of: 130)
                == "The first 100 of these 130 transactions are sent to the AI.")
    }

    @Test func onlyARowWithOneCategoryIsAskedAbout() throws {
        #expect(try sampleRow().takesCategory)
        for change: [String: JSONValue] in [
            ["split_lines": 2], ["is_transfer": true], ["status": "expected"],
            ["waiting_for_bank": true], ["starting_balance": true],
        ] {
            #expect(try !sampleRow(change).takesCategory, "\(change)")
        }
    }
}

/// The Linux client's `app/src/pages/search/actions.rs`.
@Suite struct CategoryChangesTests {
    private func changes(_ rows: JSONValue, isPreview: Bool = true) throws -> CategoryChanges {
        let answer: JSONValue = ["dry_run": .bool(isPreview), "results": rows]
        return try Coding.decoder.decode(
            CategoryChanges.self, from: Coding.encoder.encode(answer))
    }

    @Test func reviewAndApplySendTheSameIdentifiersAndCategory() {
        func body(_ isPreview: Bool) -> JSONValue? {
            let request = CategoryChanges.request(
                ["abc", "xyz"], to: "expenses.food", isPreview: isPreview)
            guard case .json(let body) = request.body else { return nil }
            return body
        }
        #expect(body(true)?["transaction_ids"] == ["abc", "xyz"])
        #expect(body(true)?["dry_run"] == true)
        #expect(body(true)?.with(["dry_run": false]) == body(false))
    }

    @Test func mismatchedPreviewNeverGoesToApproval() throws {
        let preview = try changes([["transaction_id": "abc", "result": "changed"]])
        #expect(preview.isAbout(["abc"], isPreview: true))
        #expect(!preview.isAbout(["abc"], isPreview: false))
        #expect(!preview.isAbout(["xyz"], isPreview: true) && !preview.isAbout([], isPreview: true))
        let odd = try changes([["transaction_id": "abc", "result": "moved"]])
        #expect(!odd.isAbout(["abc"], isPreview: true))
    }

    @Test func eachRowSaysWhatItWouldDo() throws {
        let preview = try changes([
            ["transaction_id": "a", "result": "changed"],
            ["transaction_id": "b", "result": "unchanged"],
            ["transaction_id": "c", "result": "refused", "reason": "the account is closed"],
        ])
        #expect(
            preview.rows.map { $0.words(from: "Dining", to: "Groceries") }
                == ["Dining → Groceries", "Already Groceries", "The account is closed"])
        #expect(preview.changed == 1 && preview.action == "Change 1 Category")
        let done = try changes(
            [
                ["transaction_id": "a", "result": "changed", "id": "z"],
                ["transaction_id": "b", "result": "changed", "id": "b"],
            ], isPreview: false)
        #expect(done.action == "Change 2 Categories" && done.replaced == ["a": "z"])
    }
}
