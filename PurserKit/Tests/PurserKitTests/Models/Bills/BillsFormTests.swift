import Testing

@testable import PurserKit

/// Ported from the web's `ScheduleForm.test.tsx` and the Linux client's form tests.
@Suite struct BillsFormTests {
    private let values = BillsSamples.values

    private func new() -> ScheduleForm {
        ScheduleForm(accounts: BillsSamples.accounts, account: nil, today: BillsSamples.today)
    }

    private func edit(_ fields: [String: JSONValue] = [:]) -> ScheduleForm {
        ScheduleForm(
            accounts: BillsSamples.accounts, existing: BillsSamples.schedule(fields),
            today: BillsSamples.today)
    }

    @Test func aNewScheduleSendsEveryField() {
        var form = new()
        #expect(form.account == "assets.checking")
        #expect(form.missing == "Enter a payee (or a memo) to save.")
        form.payee = " Example Gym "
        form.amount = Money("-45.00")
        form.target = "expenses.health"
        #expect(form.missing == nil)
        #expect(values.summary(form) == "Repeats monthly on the 14")
        #expect(form.request.method == "POST")
        #expect(form.request.path == "/schedules")
        #expect(
            form.request.sent == [
                "account": "assets.checking", "payee": "Example Gym", "memo": nil,
                "category": "expenses.health", "counterparty_account": nil, "once": false,
                "rrule": "FREQ=MONTHLY;BYMONTHDAY=14", "dtstart": "2026-12-14", "ends_on": nil,
                "date_type": "fixed", "autopost_policy": "auto_post", "amount_type": "fixed",
                "amount": "-45.00", "estimate_basis": nil, "amount_match": "exact",
                "within_amount": nil, "within_percent": nil, "match_days": 3,
                "payee_match": "automatic", "payee_match_texts": [], "lines": [],
                "on_difference": "line", "difference_target": nil, "propose": false,
            ])
    }

    @Test func aMemoAloneIsEnough() {
        var form = new()
        form.memo = "Family plan"
        #expect(form.missing == nil)
        #expect(form.matchedWords == "Family plan")
    }

    @Test func aNewScheduleStartsOnAnOpenAccount() {
        let closed = BillsSamples.account("o", "Old", "assets.old", "checking", closed: true)
        let virtual = BillsSamples.account("v", "All", "assets", "asset", virtual: true)
        let form = ScheduleForm(
            accounts: [virtual, closed] + BillsSamples.accounts, account: nil,
            today: BillsSamples.today)
        #expect(form.account == "assets.checking")
        #expect(form.openAccounts.map(\.id) == ["a", "c"])
    }

    // MARK: When it happens

    @Test func anEditSendsTheRuleOnlyWhenItChanged() {
        var form = edit([
            "rrule": "FREQ=MONTHLY;BYMONTHDAY=3;UNTIL=20271231\nEXDATE:20270203",
            "ends_on": "2027-12-31",
        ])
        #expect(form.request.method == "PATCH")
        #expect(form.request.path == "/schedules/s1")
        for name in ["rrule", "ends_on", "once", "lines", "payee_match", "propose", "account"] {
            #expect(form.request.sent[name] == nil, "\(name)")
        }
        form.picker.day = 5
        #expect(
            form.request.sent["rrule"]
                == "FREQ=MONTHLY;BYMONTHDAY=5;UNTIL=20271231\nEXDATE:20270203")
        #expect(form.request.sent["ends_on"] == nil)
        form.endsOn = nil
        #expect(form.request.sent["ends_on"] == .null)
    }

    @Test func madeToHappenOnceItHappensOnItsNextDate() {
        var form = edit()
        form.picker.cadence = .once
        #expect(form.start.iso == "2027-01-01")
        #expect(form.request.sent["once"] == true)
        #expect(form.request.sent["rrule"] == nil)
        #expect(values.summary(form) == "Happens once on Jan 1, 2027")
        let once = edit(["rrule": "FREQ=DAILY;COUNT=1", "once": true, "dtstart": "2026-12-20"])
        #expect(once.start.iso == "2026-12-20")
        #expect(once.request.sent["once"] == nil, "it already does")
    }

    @Test func theSummaryNamesTheLastDate() {
        var form = new()
        form.endsOn = LedgerDay("2027-06-30")
        #expect(values.summary(form) == "Repeats monthly on the 14, until Jun 30, 2027")
        form.picker.cadence = .custom
        #expect(values.summary(form) == "Repeats by the rule you write.")
        form.payee = "Example Gym"
        #expect(form.missing == "Enter the repeat rule to save.")
    }

    // MARK: Amount and card payment

    @Test func theKindOfAmountProposesHowItIsMatched() {
        var form = edit()
        form.amountType = "estimated"
        #expect(form.amountMatch == "any")
        #expect(form.request.sent["estimate_basis"] == "rolling_avg_3")
        form.amountMatch = "within"
        #expect(form.missing == "Enter an amount or a percent to save.")
        form.withinPercent = Money("2")
        #expect(form.missing == nil)
        form.amountType = "estimated"
        #expect(form.amountMatch == "within", "nothing changed")
        form.amountType = "fixed"
        #expect(form.amountMatch == "exact")
        #expect(form.request.sent["within_percent"] == .null)
        #expect(form.request.sent["estimate_basis"] == .null)
    }

    @Test func onlyATransferCanPayTheOtherAccountsBalance() {
        var form = new()
        #expect(!form.estimateBases.contains("counterparty_balance"))
        form.target = "[liabilities.card]"
        #expect(form.estimateBases.last == "counterparty_balance")
    }

    @Test func aCardPaymentIsSizedFromItsStatement() {
        var form = new()
        #expect(form.card == nil)
        form.target = "[liabilities.card]"
        #expect(form.card?.name == "Rewards Card")
        #expect(form.missing == nil, "a transfer needs no payee")
        #expect(form.request.sent["payment_amount"] == nil)
        form.paymentAmount = "statement_balance"
        #expect(form.amountMatch == "any")
        let sent = form.request.sent
        #expect(sent["counterparty_account"] == "liabilities.card")
        #expect(sent["category"] == .null)
        #expect(sent["payment_amount"] == "statement_balance")
        #expect(sent["later_estimate"] == "statement_average")
        #expect(sent["later_window"] == 6)
        #expect(sent["lines"] == nil)
    }

    @Test func aPaymentOfTheSpendingSoFarHasNoLaterEstimate() {
        var form = new()
        form.target = "[liabilities.card]"
        form.paymentAmount = "cycle_to_date"
        #expect(form.laterEstimate == "none")
        #expect(form.isEstimated)
        #expect(!form.averagesStatements)
        #expect(form.request.sent["later_estimate"] == "none")
        #expect(form.request.sent["later_window"] == nil)
        #expect(form.previewRequest?.sent["payment_amount"] == "cycle_to_date")
        #expect(form.previewRequest?.sent["later_window"] == nil)
        // Still the person's to change, and the same payment chosen again keeps it.
        form.laterEstimate = "same_cycle_last_year"
        form.paymentAmount = "cycle_to_date"
        #expect(form.laterEstimate == "same_cycle_last_year")
        #expect(form.averagesStatements)
        #expect(form.request.sent["later_window"] == 6)
        // Another payment keeps a chosen estimate, and needs one again after none.
        form.paymentAmount = "minimum_due"
        #expect(form.laterEstimate == "same_cycle_last_year")
        form.laterEstimate = "none"
        form.paymentAmount = "statement_balance"
        #expect(form.laterEstimate == "statement_average")
    }

    @Test func turningTheCardPaymentOffClearsAllThree() {
        var form = edit([
            "counterparty_account_id": "c", "category_path": nil, "payee": nil,
            "payment_amount": "statement_balance", "later_estimate": "fixed", "later_window": 6,
        ])
        #expect(form.target == "[liabilities.card]")
        form.paymentAmount = nil
        for name in ["payment_amount", "later_estimate", "later_window"] {
            #expect(form.request.sent[name] == .null, "\(name)")
        }
    }

    // MARK: Matching

    @Test func theBankTextsAreAList() {
        var form = new()
        form.payee = "City Water"
        #expect(form.automaticMatch == "Looks like the payee")
        #expect(values.lookedFor(form, nil) == "The bank's text has the words City Water.")
        form.payeeMatch = "contains"
        #expect(form.texts.count == 1, "one to type in")
        #expect(form.missing == "Enter a bank text to save, or choose Looks like the payee.")
        form.texts = [BankText(" CITY WATER "), BankText("C-T.Y", anywhere: true), BankText()]
        #expect(
            form.missing
                == "A text looked for inside a longer word needs at least four letters or digits."
        )
        form.texts[1].text = "CTYWTR"
        #expect(form.missing == nil)
        #expect(
            form.request.sent["payee_match_texts"] == [
                ["text": "CITY WATER", "anywhere": false], ["text": "CTYWTR", "anywhere": true],
            ])
        form.payeeMatch = "equals"
        #expect(form.missing != nil)
        form.exactText = "CITY WATER UTIL PMT"
        #expect(
            form.request.sent["payee_match_texts"]
                == [["text": "CITY WATER UTIL PMT", "anywhere": false]])
        form.payeeMatch = "contains"
        #expect(form.texts.count == 3, "what was typed is still there")
    }

    @Test func anEditSendsTheBankTextsOnlyWhenTheyChanged() {
        var form = edit([
            "payee_match": "contains",
            "payee_match_texts": [["text": "EXAMPLE PROP", "anywhere": false]],
        ])
        #expect(form.texts == [BankText("EXAMPLE PROP")])
        #expect(form.request.sent["payee_match_texts"] == nil)
        form.payeeMatch = "automatic"
        #expect(form.request.sent["payee_match"] == "automatic")
        #expect(form.request.sent["payee_match_texts"] == [])
    }

    @Test func aTransferIsFoundByItsOtherAccount() {
        var form = new()
        form.payee = "typed before the transfer was chosen"
        form.target = "[liabilities.card]"
        #expect(form.automaticMatch == "Names the other account")
        #expect(form.request.sent["payee"] == .null)
        #expect(form.previewRequest?.sent["counterparty_account"] == "liabilities.card")
        #expect(form.previewRequest?.sent["payee"] == .null)
        var answer = preview()
        answer.transferText = .init(accountName: "Rewards Card", transferWords: true)
        #expect(
            values.lookedFor(form, answer)
                == "The bank's text has the name Rewards Card, or a word such as payment or "
                + "transfer.")
        // An agent gave this one a payee.
        let named = edit(["counterparty_account_id": "c", "category_path": nil])
        #expect(named.automaticMatch == "Looks like the payee")
        #expect(named.previewRequest?.sent["payee"] == "Example Property Co")
        #expect(named.request.sent["payee"] == .null, "and it is left alone")
    }

    @Test func thePreviewAsksWithTheRuleAsSavingWouldLeaveIt() {
        let stored = "FREQ=MONTHLY;BYMONTHDAY=3;UNTIL=20271231\nEXDATE:20270203"
        var form = edit(["rrule": .string(stored), "ends_on": "2027-12-31"])
        func asked() -> JSONValue? { form.previewRequest?.sent["rrule"] }
        #expect(form.previewRequest?.sent["schedule_id"] == "s1")
        #expect(asked() == .string(stored))
        form.picker.day = 5
        #expect(asked() == "FREQ=MONTHLY;BYMONTHDAY=5;UNTIL=20271231\nEXDATE:20270203")
        form.endsOn = nil
        #expect(asked() == "FREQ=MONTHLY;BYMONTHDAY=5\nEXDATE:20270203")
        form.picker.cadence = .once
        #expect(asked() == nil)
        #expect(form.previewRequest?.sent["once"] == true)
        form.picker.cadence = .custom
        form.picker.custom = " "
        #expect(form.previewRequest == nil, "no rule yet")
    }

    @Test func aToleranceIsAskedAboutOnlyWhenItIsOne() {
        var form = edit()
        form.withinAmount = Money("5")
        #expect(form.previewRequest?.sent["within_amount"] == .null, "not chosen")
        form.amountMatch = "within"
        #expect(form.previewRequest?.sent["within_amount"] == "5")
        form.withinAmount = Money("0")
        #expect(form.previewRequest?.sent["within_amount"] == .null)
    }

    private func preview(
        _ low: String? = nil, _ high: String? = nil, expected: String? = nil
    ) -> MatchPreview {
        BillsSamples.decode([
            "rows": [], "scanned": 0, "matched": 0, "expected_basis": nil, "transfer_text": nil,
            "expected_amount": expected.map { .string($0) } ?? .null,
            "amount_low": low.map { .string($0) } ?? .null,
            "amount_high": high.map { .string($0) } ?? .null,
        ])
    }

    @Test func theAmountCriterionSaysWhatItAcceptsInFigures() {
        let one = preview("-86.0000", "-86.0000", expected: "-86.0000")
        let range = preview("-107.50", "-64.50", expected: "-86.00")
        var form = new()
        #expect(values.accepted(form, nil) == nil)
        #expect(values.accepted(form, preview()) == "Enter the amount above.")
        #expect(values.accepted(form, one) == "Matches only -$86.00")
        #expect(values.accepted(form, preview(expected: "-86.00")) == nil)
        #expect(values.accepted(form, range) == "Matches -$107.50 to -$64.50")
        form.amountType = "estimated"
        #expect(values.accepted(form, one) == "The amount above is not compared.")
        form.amountMatch = "within"
        #expect(values.accepted(form, range) == "Around the estimate, now -$107.50 to -$64.50")
        form.amountMatch = "exact"
        #expect(values.accepted(form, one) == "Matches the estimate only, now -$86.00")
        #expect(
            values.accepted(form, preview())
                == "There is no estimate yet, so the amount is not compared.")
    }

    @Test(arguments: [
        (true, true, true, "matches"), (false, true, true, "bank text differs"),
        (true, false, true, "amount differs"), (true, false, false, "amount and date differ"),
        (false, false, false, "bank text, amount and date differ"),
    ])
    func aVerdictNamesWhatDiffers(text: Bool, amount: Bool, date: Bool, words: String) {
        let row: MatchPreview.Row = BillsSamples.decode([
            "transaction_id": "t", "date": "2026-12-01", "payee": "CITY WATER",
            "description": "CITY WATER", "amount": "-86.00", "bank_text_agrees": .bool(text),
            "amount_agrees": .bool(amount), "date_agrees": .bool(date),
            "matches": .bool(text && amount && date),
        ])
        #expect(row.verdict == words)
        #expect(row.bankWords.text == "CITY WATER")
        #expect(row.bankWords.more == nil)
    }

    // MARK: Split

    @Test func aSplitNeedsTwoLinesAndAddsUpExactly() {
        var form = new()
        form.payee = "Example Utility"
        form.amount = Money("-95.00")
        form.split.start()
        #expect(form.split.lines.count == 2)
        #expect(form.missing == "Finish the split to save.")
        let ids = form.split.lines.map(\.id)
        form.split[ids[0]]?.category = "expenses.power"
        form.split[ids[0]]?.amount = Money("-60.10")
        #expect(
            form.split.problem == "Each line needs a category or account and an amount.")
        form.split[ids[1]]?.category = "expenses.water"
        form.split[ids[1]]?.amount = Money("-29.90")
        form.split[ids[1]]?.memo = " meter "
        #expect(form.missing == nil)
        #expect(
            values.total(
                of: form.split, expecting: form.amount, isEstimated: false, currency: "USD")
                == "The lines add up to -$90.00; the schedule expects -$95.00.")
        #expect(
            values.total(
                of: form.split, expecting: Money("-90"), isEstimated: true, currency: "USD")
                == "The lines add up to -$90.00.")
        form.split.mark(ids[1], takesDifference: true)
        #expect(
            form.request.sent["lines"] == [
                ["category": "expenses.power", "amount": "-60.10", "memo": nil],
                [
                    "category": "expenses.water", "amount": "-29.90", "memo": "meter",
                    "takes_difference": true,
                ],
            ])
        form.split[ids[1]]?.category = "[liabilities.card]"
        #expect(form.split[ids[1]]?.takesDifference == false, "a transfer cannot take it")
        form.split.remove(ids[0])
        #expect(form.split.problem == "A split needs two or more lines.")
    }

    @Test func theDifferenceCanHaveItsOwnCategory() {
        var form = edit(Self.split)
        form.split.onDifference = "category"
        #expect(form.split.problem == "Choose the category the difference goes to.")
        form.split.differenceCategory = "expenses.fees"
        #expect(form.missing == nil)
        #expect(form.request.sent["on_difference"] == "category")
        #expect(form.request.sent["difference_target"] == "expenses.fees")
        form.split.onDifference = "ask"
        #expect(form.request.sent["difference_target"] == .null)
    }

    @Test func aLoansLinesAreMarkedInPairs() {
        var form = edit(Self.split)
        let ids = form.split.lines.map(\.id)
        form.split[ids[0]]?.fromLoanTerms = true
        #expect(form.split.problem == "Mark the loan account and its interest category.")
        form.split[ids[1]]?.fromLoanTerms = true
        form.split[ids[1]]?.category = "[liabilities.loan]"
        #expect(form.split.problem == nil)
    }

    @Test func unchangedLinesAreNotSent() {
        var form = edit(Self.split)
        #expect(form.split.lines[1].takesDifference, "named by its category, the older way")
        #expect(form.request.sent["lines"] == nil)
        form.split[form.split.lines[0].id]?.memo = "now with a memo"
        #expect(form.request.sent["lines"] != nil)
        form.split.removeAll()
        #expect(form.request.sent["lines"] == [], "an empty list takes the split away")
    }

    private static let split: [String: JSONValue] = [
        "on_difference": "line", "difference_target": "expenses.water",
        "lines": [
            ["category": "expenses.power", "amount": "-60.1000"],
            ["category": "expenses.water", "amount": "-29.9000"],
        ],
    ]
}
