import Foundation
import Testing

@testable import PurserKit

/// The split's lines and its card. Ported from the Linux client's `register/forms.rs` and
/// `splits.rs`.
struct SplitDraftTests {
    /// A quotient has more digits than the server's amounts ever do.
    @Test(arguments: [
        ("15.11", "70.00", 22), ("25.11", "70.00", 36), ("-25.11", "-70.00", 36),
        ("1", "3", 33), ("1", "8", 13), ("0.0001", "9999999999999999.9999", 0),
    ])
    func everyShareHasItsPercent(_ part: String, _ total: String, _ percent: Int) throws {
        #expect(try #require(Money(part)).percentBySize(of: #require(Money(total))) == percent)
    }

    private func saved(_ lines: [JSONValue], amount: String = "-100.0000") throws -> SplitDraft {
        let row: JSONValue = [
            "amount": .string(amount),
            "split": ["account_path": "assets.checking", "lines": .array(lines)],
        ]
        let read = try Coding.decoder.decode(SavedSplit.self, from: Coding.encoder.encode(row))
        return try #require(SplitDraft(read))
    }

    private func new(_ amount: String = "-10.0000") throws -> SplitDraft {
        SplitDraft(try sampleRow(["amount": .string(amount)]), account: "assets.checking")
    }

    @Test func aNewSplitStartsWithTheRowAndAnEmptyLine() throws {
        let draft = try new()
        #expect(draft.lines.map(\.category) == ["expenses.dining", ""])
        #expect(draft.lines[0].amount == Money("-10") && draft.lines[1].amount == nil)
        #expect(draft.left?.isZero == true && draft.problem != nil && !draft.isSaved)
    }

    @Test func aSplitAddsUpExactly() throws {
        var draft = try new()
        let (first, last) = (draft.lines[0].id, draft.lines[1].id)
        draft.setAmount(Money("-6.70"), of: first)
        draft.setCategory("expenses.taxes", of: last)
        draft.setAmount(Money("-3.20"), of: last)
        #expect(draft.leftWords(sampleValues, currency: "USD") == "Left to assign: -$0.10")
        #expect(draft.problem == "The lines must add up to the transaction's amount.")
        draft.setAmount(Money("-3.30"), of: last)
        #expect(draft.leftWords(sampleValues, currency: "USD") == "Left to assign: $0.00")
        #expect(draft.problem == nil)
        draft.remove(last)
        #expect(draft.problem == "A split needs at least two lines.")
    }

    @Test func theLastLineTakesWhatIsLeft() throws {
        var draft = try new()
        draft.setAmount(Money("-6.70"), of: draft.lines[0].id)
        draft.fillLast()
        #expect(draft.lines[1].amount == Money("-3.3"))
        draft.fillLast()
        #expect(draft.lines[1].amount == Money("-3.3"))
    }

    @Test func theRestGoesToUncategorized() throws {
        var draft = try new()
        draft.setAmount(Money("-6.00"), of: draft.lines[0].id)
        draft.putRest()
        // It takes the empty line before it adds one.
        #expect(draft.lines.map(\.category) == ["expenses.dining", "expenses.uncategorized"])
        #expect(draft.lines[1].amount == Money("-4"))
        draft.setAmount(Money("-7.00"), of: draft.lines[0].id)
        draft.setAmount(Money("-1.00"), of: draft.lines[1].id)
        draft.putRest()
        #expect(draft.lines[1].amount == Money("-3"))
        // A line that comes to nothing goes.
        draft.setAmount(Money("-10.00"), of: draft.lines[0].id)
        draft.setAmount(Money("4.00"), of: draft.lines[1].id)
        draft.putRest()
        #expect(draft.lines.count == 1)
        draft.setAmount(Money("-12.00"), of: draft.lines[0].id)
        draft.putRest()
        #expect(draft.lines.last?.category == "income.uncategorized")
        #expect(draft.lines.last?.amount == Money("2"))
    }

    @Test func oneLineAtMostTakesTheDifference() throws {
        var draft = try new()
        let (first, last) = (draft.lines[0].id, draft.lines[1].id)
        draft.setTakesDifference(true, of: first)
        draft.setCategory("expenses.taxes", of: last)
        draft.setTakesDifference(true, of: last)
        #expect(draft.lines.map(\.takesDifference) == [false, true])
        // Money that goes to an account is no difference.
        draft.setCategory("[assets.savings]", of: last)
        #expect(draft.lines.map(\.takesDifference) == [false, false])
        draft.setTakesDifference(true, of: last)
        #expect(!draft.lines[1].takesDifference)
    }

    @Test func aLineSentHasItsMemoAndItsBankRows() throws {
        var draft = try saved([
            ["target": "expenses.dining", "amount": "-60.0000", "memo": "Lunch"],
            ["target": "[assets.savings]", "amount": "-40.0000", "backing_ids": ["b", "a"]],
        ])
        draft.setMemo("  ", of: draft.lines[0].id)
        #expect(
            draft.body(reviewed: false) == [
                ["category": "expenses.dining", "amount": "-60.0000", "backing_ids": []],
                [
                    "category": "[assets.savings]", "amount": "-40.0000",
                    "backing_ids": ["a", "b"],
                ],
            ])
    }

    @Test func aReviewedEditLeavesAnUnchangedMergeAlone() throws {
        var draft = try saved([
            ["target": "expenses.dining", "amount": "-60.0000"],
            [
                "target": "[assets.savings]", "amount": "-40.0000", "backing_ids": ["a"],
                "merge_id": "m1", "merge_kind": "feed_rows",
            ],
        ])
        let line = draft.lines[1].id
        #expect(draft.body(reviewed: true)[1]["backing_ids"] == nil)
        #expect(draft.body(reviewed: false)[1]["backing_ids"] == ["a"])
        #expect(draft.correction["amount"] == nil)
        draft.setBacking([], of: line)
        #expect(draft.body(reviewed: true)[1]["backing_ids"] == [])
        draft.total = Money("-120")
        #expect(draft.correction["amount"] == "-120")
        #expect(draft.correction["account"] == "assets.checking")
    }

    @Test func anotherAccountForgetsTheBankRows() throws {
        var draft = try saved([
            ["target": "expenses.dining", "amount": "-60.0000"],
            ["target": "[assets.savings]", "amount": "-40.0000", "backing_ids": ["a"]],
        ])
        let line = draft.lines[1].id
        #expect(draft.lines[1].wanted == Money("40"))
        #expect(draft.lines[1].standing != nil)
        draft.setCategory("[assets.cash]", of: line)
        #expect(draft.lines[1].backing.isEmpty && draft.lines[1].standing == nil)
    }

    @Test func aRecommendedSplitThatWasChangedIsOneDecision() throws {
        let line: JSONValue = [
            "target": "[assets.savings]", "amount": "-1.2345", "backing_ids": ["b"],
        ]
        let draft = SplitDraft(
            [try Coding.decoder.decode(SavedSplit.Line.self, from: Coding.encoder.encode(line))],
            total: Money("-1.2345"), account: "assets.checking")
        #expect(draft.decision["decision"] == "edit_then_accept")
        #expect(
            draft.decision["edits"]?["lines"] == [
                [
                    "target": "[assets.savings]", "amount": "-1.2345", "memo": nil,
                    "backing_ids": ["b"],
                ]
            ])
    }

    // MARK: What a line waits for

    private func state(_ changes: [String: JSONValue]) throws -> SplitLineState? {
        let line: JSONValue = ["target": "[assets.savings]", "amount": "-40.0000"]
        let draft = try saved([line.with(changes)])
        return SplitLineState(draft.lines[0], in: sampleContext())
    }

    @Test func aLineToAnotherAccountSaysWhatItWaitsFor() throws {
        let waiting = try #require(try state(["unbacked": true]))
        #expect(
            waiting.words == "A split entry on Rainy Day Savings, waiting for its bank transaction."
        )
        #expect(waiting.release == nil)
        let automatic = try #require(
            try state([
                "backing_ids": ["a"],
                "backed_automatically": ["suggestion_id": "s1", "at": "2026-12-10T08:00:00Z"],
            ]))
        #expect(
            automatic.words
                == "Matched to a bank transaction on Rainy Day Savings, automatically on Dec 10.")
        #expect(automatic.release == .detach(suggestion: "s1"))
        let merged = try #require(
            try state([
                "backing_ids": ["a", "b"], "merge_id": "m1", "merge_kind": "feed_rows",
            ]))
        #expect(merged.words == "Matched to 2 bank transactions on Rainy Day Savings.")
        guard case .unmerge("m1", false, let question)? = merged.release else {
            Issue.record("no Undo Match")
            return
        }
        #expect(question.hasPrefix("The split entry is back on its account"))
        let kept = try #require(try state(["merge_id": "m1", "merge_kind": "kept"]))
        #expect(kept.words.hasPrefix("Kept: a split entry on Rainy Day Savings"))
        // Nothing was matched, so there is no match to undo.
        #expect(kept.release?.title == "Undo Keep" && kept.release?.ask == "Undo Keep?")
        #expect(merged.release?.title == "Undo Match" && merged.release?.ask == "Undo match?")
        let earlier = try #require(try state(["backing_ids": ["a"]]))
        #expect(earlier.words.hasPrefix("Matched in an earlier version of Purser: its bank"))
        #expect(earlier.release == nil)
        #expect(try state([:]) == nil)
    }
}

struct SplitCardTests {
    private let names = PathNames([
        (path: "income.salary", name: "Salary"), (path: "income.refunds", name: "Refunds"),
        (path: "expenses.taxes", name: "Taxes"), (path: "expenses.groceries", name: "Groceries"),
        (path: "expenses.utilities", name: "Utilities"),
        (path: "assets.savings", name: "Rainy Day Savings"),
        (path: "assets.checking", name: "Everyday Checking"),
    ])

    private func line(_ target: String, _ amount: String, waiting: Bool = false) -> SplitCard.Input
    {
        .init(target: target, amount: Money(amount)!, isWaiting: waiting)
    }

    @Test func aPaycheckGroupsIncomeExpensesAndTransfers() throws {
        let card = try #require(
            SplitCard(
                [
                    line("expenses.taxes", "-812.40"), line("income.salary", "6250.00"),
                    line("[assets.savings]", "-500.00", waiting: true),
                    line("income.refunds", "0.5"),
                ], account: "assets.checking", names: names))
        #expect(card.title == "Split into 4 lines")
        #expect(card.groups.map(\.kind) == [.income, .expenses, .transfers])
        #expect(card.groups[0].subtotal == Money("6250.50"))
        #expect(card.groups[0].lines.map(\.name) == ["Salary", "Refunds"])
        #expect(card.groups[2].lines[0].name == "To Rainy Day Savings")
        #expect(card.groups[2].lines[0].isWaiting)
        #expect(card.groups.flatMap(\.lines).allSatisfy { $0.share == nil })
        #expect(card.total == Money("4938.10"))
        #expect(card.totalLabel == "Deposited to Everyday Checking")
        let spoken = card.spoken(sampleValues, currency: "USD")
        #expect(spoken.contains("To Rainy Day Savings"))
        #expect(spoken.contains("waiting for its bank transaction"))
    }

    @Test func oneKindOfLineShowsEachShare() throws {
        let card = try #require(
            SplitCard(
                [line("expenses.utilities", "-40.00"), line("expenses.groceries", "-80.00")],
                account: "assets.checking", names: names))
        #expect(card.groups[0].lines.map(\.name) == ["Groceries", "Utilities"])
        #expect(card.groups[0].lines.map(\.share) == [67, 33])
        #expect(plain(card.spoken(values("de_DE"), currency: "EUR")).contains("67 %"))
        #expect(card.totalLabel == "Paid from Everyday Checking")
    }

    @Test func aLineAgainstTheTotalHidesTheShares() throws {
        let card = try #require(
            SplitCard(
                [line("expenses.groceries", "-80.00"), line("expenses.utilities", "10.00")],
                account: "assets.checking", names: names))
        #expect(card.groups[0].lines.allSatisfy { $0.share == nil })
    }

    @Test func aSumThatCannotBeKeptIsNotKnown() throws {
        let most = String(repeating: "9", count: 38)
        #expect(Money.sum([try #require(Money(most)), try #require(Money("1"))]) == nil)
        let card = try #require(
            SplitCard(
                [line("expenses.groceries", "-\(most)"), line("expenses.utilities", "-1")],
                account: "assets.checking", names: names))
        #expect(card.total == nil && card.groups[0].subtotal == nil)
        #expect(card.groups[0].lines.allSatisfy { $0.share == nil })
        #expect(card.spoken(sampleValues, currency: "USD").hasSuffix("not known"))
    }

    @Test func seenFromAnotherAccountItsLineIsMarked() throws {
        let card = try #require(
            SplitCard(
                [line("expenses.groceries", "-60.00"), line("[assets.savings]", "-40.00")],
                account: "assets.checking", names: names, seenFrom: "assets.savings"))
        #expect(
            card.groups.flatMap(\.lines).filter(\.isThisAccount).map(\.name)
                == ["To Rainy Day Savings"])
        #expect(SplitCard([], account: "assets.checking", names: names) == nil)
    }

    @Test func sharesRoundHalfUp() {
        #expect(Money("587.13")!.percentBySize(of: Money("-1077.13")!) == 55)
        #expect(Money("1")!.percentBySize(of: Money("8")!) == 13)
        #expect(Money("1")!.percentBySize(of: Money("0")!) == nil)
    }
}
