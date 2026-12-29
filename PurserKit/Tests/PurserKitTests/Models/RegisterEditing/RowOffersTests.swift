import Foundation
import Testing

@testable import PurserKit

/// What each kind of row offers: the web's rules, state by state.
struct RowOffersTests {
    private func offers(_ changes: [String: JSONValue] = [:]) throws -> RowOffers {
        RowOffers(try sampleRow(changes))
    }

    @Test func aPostedBankRowIsCorrectedThroughAReview() throws {
        let offers = try offers()
        #expect(offers.edit == .reviewed && offers.category && offers.split && offers.void)
        #expect(offers.findTransfer && offers.asksModel && offers.duplicate)
        #expect(!offers.delete && !offers.post && !offers.restore && !offers.markPaid)
        #expect(!offers.unlinkTransfer && !offers.occurrence && offers.lock == nil)
    }

    @Test func aPendingBankRowOnlyTakesACategory() throws {
        let row = try offers(["status": "pending", "category_source": "ai"])
        #expect(row.edit == nil && row.category && row.confirmCategory && row.split)
        #expect(try !offers(["status": "pending", "category_source": "person"]).confirmCategory)
        #expect(
            try !offers([
                "status": "pending", "category_source": "ai",
                "category_path": "expenses.uncategorized",
            ]).confirmCategory)
        #expect(try !offers(["category_source": "ai"]).confirmCategory)
    }

    /// The interest of a loan payment is in no field of a new row.
    @Test func aLoanPaymentWithItsInterestIsNotDuplicated() throws {
        let payment: [String: JSONValue] = [
            "is_transfer": true, "transfer_account_path": "liabilities.loan",
        ]
        #expect(try offers(payment).duplicate)
        #expect(
            try !offers(payment.merging(["remainder_amount": "-85.2000"]) { $1 }).duplicate)
    }

    @Test func everyLiveSplitOpensAgain() throws {
        // On an account without a feed nothing waits for the bank; then an entered paycheck.
        for changes: [String: JSONValue] in [
            ["origin": "human"], ["origin": "rule", "schedule_id": "s1"], ["origin": "import"],
        ] {
            let row = try offers(
                changes.merging(["status": "pending", "split_lines": 3]) { $1 })
            #expect(row.openSplit && row.removeSplit && !row.split)
        }
        #expect(try offers(["split_lines": 2]).openSplit)
        #expect(try !offers().openSplit)
        let voided = try offers(["split_lines": 2, "void": ["amount": "-4.5000"]])
        #expect(!voided.openSplit && !voided.removeSplit)
        // The server removes the split of no planned row.
        #expect(try !offers(["status": "expected", "split_lines": 2]).removeSplit)
    }

    @Test func aManualTransactionIsEditedAtOnceAndDeleted() throws {
        let waiting = try offers([
            "status": "pending", "origin": "human", "waiting_for_bank": true,
        ])
        #expect(waiting.edit == .inPlace && waiting.delete && waiting.markPaid)
        #expect(!waiting.post && !waiting.void && !waiting.asksModel)
        let ahead = try offers(["status": "expected", "origin": "agent"])
        #expect(ahead.edit == .inPlace && ahead.delete && ahead.markPaid && !ahead.occurrence)
        let counted = try offers(["status": "pending", "origin": "human"])
        #expect(counted.post && counted.void && !counted.delete && counted.edit == nil)
    }

    @Test func aRowImportedAheadIsNotEditedButDeleted() throws {
        let row = try offers(["status": "expected"])
        #expect(row.edit == nil && row.delete && row.markPaid)
    }

    @Test func anOccurrenceIsEnteredOverriddenAndSkipped() throws {
        let planned = try offers([
            "status": "expected", "origin": "rule", "schedule_id": "s1",
        ])
        #expect(planned.occurrence && planned.markPaid && !planned.delete && !planned.void)
        #expect(planned.edit == nil)
        let entered = try offers([
            "status": "pending", "origin": "rule", "schedule_id": "s1", "waiting_for_bank": true,
        ])
        #expect(entered.edit == .inPlace && entered.markPaid && entered.void)
        #expect(!entered.occurrence && !entered.delete)
    }

    @Test func aTransferByHandIsEditedFromEitherSide() throws {
        let transfer: [String: JSONValue] = [
            "is_transfer": true, "transfer_account_path": "assets.savings", "origin": "human",
            "transfer_editable": true, "category_path": nil,
        ]
        let pending = try offers(
            transfer.merging(["status": "pending", "waiting_for_bank": true]) { $1 })
        #expect(pending.edit == .inPlace && pending.findBankTransfer && pending.void)
        #expect(!pending.findTransfer && !pending.delete)
        #expect(try offers(transfer).edit == .reviewed)
        #expect(try offers(transfer).void)
    }

    @Test func aLinkedTransferIsUnlinkedAndNotVoided() throws {
        let row = try offers([
            "is_transfer": true, "transfer_account_path": "assets.savings",
            "has_linked_originals": true, "category_path": nil,
        ])
        #expect(row.unlinkTransfer && !row.void && row.edit == .reviewed && !row.split)
    }

    @Test func aSplitKeepsItsLines() throws {
        let row = try offers(["split_lines": 2])
        #expect(row.edit == .reviewed && !row.split && !row.category && !row.void)
        #expect(!row.duplicate && !row.findTransfer)
    }

    @Test func aVoidedRowOnlyComesBack() throws {
        let row = try offers(["void": ["amount": "-4.5000", "note": "Twice"]])
        #expect(row.restore && row.edit == nil && !row.void && !row.category && !row.split)
        #expect(row.lock?.name == "Voided")
    }

    @Test(arguments: [
        ("value_change", "Value change"), ("opening_balance", "Opening balance"),
        ("starting_balance", "Starting balance"), ("balance_adjustment", "Balance adjustment"),
    ])
    func aRowPurserMadeSaysWhyItIsLocked(flag: String, name: String) throws {
        let row = try offers([flag: true])
        #expect(row.lock?.name == name)
        #expect(row.edit == nil && !row.category && !row.split && !row.void && !row.findTransfer)
        #expect(row.reverseValueChange == (flag == "value_change"))
    }

    @Test func onlyARecordedTradeLocksItsCash() throws {
        let marked = try offers(["securities_trade": true, "category_path": nil])
        #expect(marked.lock == nil && marked.category && marked.edit == nil)
        let recorded = try offers([
            "securities_trade": true, "securities_trade_locked": true, "category_path": nil,
        ])
        #expect(recorded.lock?.name == "Securities trade" && !recorded.category)
    }

    @Test func aMergedRowComesApartAgain() throws {
        let row = try offers(["merge": ["merge_id": "m1", "automatic": false, "covers": []]])
        #expect(row.unmerge == "m1" && row.lock?.name == "Matched" && !row.void)
    }

    @Test func anAdjustmentIsAccepted() throws {
        let row = try offers(["needs_review": true, "review_reason": "reconciliation_adjustment"])
        #expect(row.acceptAdjustment)
    }

    @Test func aReaderIsOfferedNothingButTheReason() throws {
        let row = RowOffers(try sampleRow(["value_change": true]), canWrite: false)
        #expect(row.lock != nil && row.edit == nil && !row.reverseValueChange)
        let plain = RowOffers(try sampleRow(), canWrite: false)
        #expect(plain.edit == nil && !plain.category && !plain.void && !plain.split)
    }
}
