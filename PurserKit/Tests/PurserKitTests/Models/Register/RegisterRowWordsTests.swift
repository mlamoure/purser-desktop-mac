import Testing

@testable import PurserKit

@Suite struct RegisterRowWordsTests {
    @Test func aPostedRow() throws {
        let row = try words()
        #expect(row.name == "Contoso Coffee")
        #expect(row.amount == "-$4.50")
        #expect(row.balance == "$1,200.00")
        #expect(row.category == "Dining")
        #expect(row.mark?.words == "Cleared: the bank posted it on Dec 11")
        #expect(row.tags.isEmpty && !row.isMoneyIn)
        // Money in says its sign; a balance never does.
        let paid = try words(["amount": "12"])
        #expect(paid.amount == "+$12.00" && paid.isMoneyIn && paid.balance == "$1,200.00")
    }

    @Test func aTransferReadsByItsOtherAccount() throws {
        let changes: [String: JSONValue] = [
            "is_transfer": true, "transfer_account_path": "assets.savings",
            "payee": "Online transfer", "description": "XFER 0042",
        ]
        let out = try words(changes)
        #expect(out.name == "Transfer to Rainy Day Savings")
        #expect(out.secondLine == "Online transfer")
        #expect(out.category == "Transfer to Rainy Day Savings")
        let noted = changes.merging(["memo": "Rent pot", "amount": "20"]) { $1 }
        #expect(try words(noted).name == "Transfer from Rainy Day Savings")
        #expect(try words(noted).secondLine == "Online transfer · Rent pot")
        // What only repeats the name is left out.
        let repeated = changes.merging(["payee": "transfer to rainy day savings"]) { $1 }
        #expect(try words(repeated).secondLine == nil)
    }

    @Test func theSecondLineIsTheMemoNeverTheBankText() throws {
        #expect(try words(["description": "POS 4417 CONTOSO"]).secondLine == nil)
        #expect(
            try words(["description": "POS 4417 CONTOSO", "memo": "Team coffee"]).secondLine
                == "Team coffee")
        // Without a payee the bank's text is all there is to call it.
        #expect(try words(["payee": nil, "description": "POS 4417"]).name == "POS 4417")
        #expect(try words(["payee": nil]).name == "—")
    }

    @Test func rowsThatNeedReviewSayWhy() throws {
        let row = try words([
            "needs_review": true, "review_reason": "uncategorized", "category_path": nil,
        ])
        #expect(row.tags.map(\.label) == ["Needs review: no category"])
        #expect(row.tags[0].needsAttention && row.isUncategorized)
        #expect(row.category == "Uncategorized")
        let adjusted = try words([
            "needs_review": true, "review_reason": "reconciliation_adjustment",
        ])
        #expect(adjusted.tags.map(\.label) == ["Needs review: reconciliation adjustment"])
        #expect(try words(["needs_review": true]).tags.map(\.label) == ["Needs review"])
        #expect(
            try words(["category_path": "expenses.uncategorized"]).isUncategorized)
    }

    @Test func expectedRowsSayWhatTheyWaitFor() throws {
        let scheduled = try words([
            "status": "expected", "schedule_id": "s1", "origin": "schedule",
        ])
        #expect(
            scheduled.tags.map(\.why)
                == ["Expected from a scheduled transaction; not in the balance yet"])
        #expect(scheduled.schedule == nil)
        let file: [String: JSONValue] = ["status": "expected"]
        #expect(
            try words(file).tags.map(\.why)
                == ["Not in the balance until the bank's transaction matches it"])
        #expect(try words(file, hasFeed: false).tags.map(\.why) == ["Not in the balance yet"])
        // A manual transaction's mark says it.
        #expect(try words(["status": "expected", "origin": "human"]).tags.isEmpty)
    }

    @Test func aScheduledRowCarriesItsSchedule() throws {
        let rent: JSONValue = ["id": "s1", "name": "Rent", "cadence": "monthly"]
        #expect(try words(["schedule": rent]).schedule?.title == "Paid Rent (monthly)")
        let ahead = try words(["schedule": rent, "schedule_id": "s1", "status": "expected"])
        #expect(ahead.schedule?.title == "Expected from Rent (monthly)")
        #expect(ahead.spoken.contains("Expected from Rent (monthly)"))
        let pinned = try words([
            "schedule": rent, "schedule_id": "s1", "status": "expected", "schedule_pinned": true,
        ])
        #expect(
            pinned.schedule?.why
                == "You edited this occurrence: the schedule's changes leave it alone.")
    }

    @Test func aVoidedRowSaysWhatItWas() throws {
        let row = try words(["amount": "0", "void": ["amount": "-4.50", "note": "Bank test row"]])
        #expect(row.isVoided && row.category == "Voided")
        #expect(row.was == "was -$4.50")
        #expect(row.categoryHelp == "Bank test row")
        #expect(row.tags.map(\.label) == ["Void"])
        #expect(try words(["void": ["amount": "-4.50", "note": nil]]).categoryHelp == nil)
    }

    @Test func aSplitGoesByItsMainLine() throws {
        let lines: JSONValue = [
            ["target": "income.salary", "amount": "3100.00"],
            ["target": "expenses.taxes", "amount": "-700.00"],
            ["target": "[assets.savings]", "amount": "-200.00", "unbacked": true],
        ]
        let changes: [String: JSONValue] = [
            "amount": "2200.00", "split_lines": 3, "split_brief": lines,
            "split_account_path": "assets.checking", "category_path": nil,
        ]
        #expect(try words(changes).category == "Salary & wages +2")
        // On money out the largest line out leads, whatever came in with it.
        #expect(
            try words(changes.merging(["amount": "-900.00"]) { $1 }).category == "Taxes +2")
        let children = try sampleRow(changes).splitLines(sampleContext().names)
        #expect(children.map(\.name) == ["Salary & wages", "Taxes", "To Rainy Day Savings"])
        #expect(children.map(\.isWaiting) == [false, false, true])
        let elsewhere = changes.merging([
            "split_account_path": "assets.savings", "split_entry": "waiting",
        ]) { $1 }
        #expect(try words(elsewhere).category == "Split from Rainy Day Savings")
        #expect(try words(elsewhere).tags.map(\.label) == ["waiting for its bank transaction"])
        #expect(try words(["split_lines": 4]).category == "Split (4)")
    }

    @Test func rowsPurserMadeHaveNoCategoryToPick() throws {
        for (flag, words) in [
            ("starting_balance", "Starting balance"), ("opening_balance", "Opening balance"),
            ("balance_adjustment", "Balance adjustment (invested cash)"),
            ("value_change", "Value change"),
        ] {
            let row = try PurserKitTests.words([flag: true, "category_path": nil])
            #expect(row.category == words && !row.isUncategorized && row.categoryHelp != nil)
        }
        #expect(try words(["securities_trade": true]).category == "Securities trade")
        let loan = try words([
            "is_transfer": true, "transfer_account_path": "assets.savings",
            "remainder_amount": "12.00", "category_path": "expenses.taxes",
        ])
        #expect(loan.categoryHelp?.hasPrefix("Split loan payment: $12.00 Taxes.") == true)
    }

    @Test func voiceOverReadsTheGateFieldsFirst() throws {
        #expect(
            try words().spoken
                == "Contoso Coffee, minus $4.50, December 10, 2026, cleared, Dining, "
                + "balance $1,200.00")
    }

    // MARK: The cleared mark

    @Test func aPersonMarksWhatTheBankHasNot() throws {
        let waiting = try words(["clearing_status": "not_cleared"]).mark
        #expect(
            waiting?.words
                == "Not cleared: in Purser since Dec 11, the online sync has not seen it yet")
        #expect(waiting?.toggled == true)
        #expect(waiting?.help.hasSuffix(". Mark it cleared") == true)
        let own = try words(["clearing_marked": true, "unmatched": "hand_entry"]).mark
        #expect(own?.toggled == false)
        #expect(
            own?.words
                == "Cleared: marked cleared on Dec 11, the online sync has not seen it yet")
        // The bank's own marks are not a person's to change.
        #expect(try words().mark?.toggled == nil)
        let pending = try words(["clearing_status": "pending"]).mark
        #expect(pending?.toggled == nil)
        #expect(pending?.words == "Pending at the bank since Dec 11: seen, not posted yet")
        #expect(try words(["clearing_status": nil]).mark == nil)
    }

    @Test func withoutAFeedNoMarkNamesABank() throws {
        for changes: [String: JSONValue] in [
            [:], ["clearing_status": "not_cleared"],
            ["clearing_marked": true, "unmatched": "hand_entry"],
        ] {
            let mark = try words(changes, hasFeed: false).mark
            #expect(mark?.words.contains("bank") == false && mark?.words.contains("sync") == false)
        }
    }

    @Test func theMarkIsOneCall() {
        let request = ClearedMark.request("t1", account: "a1", cleared: true)
        #expect(request.method == "PUT" && request.path == "/transactions/t1/cleared")
        #expect(request.body == .json(["cleared": true, "account": "a1"]))
    }
}
