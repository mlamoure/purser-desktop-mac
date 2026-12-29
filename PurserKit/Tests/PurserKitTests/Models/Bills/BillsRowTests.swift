import Testing

@testable import PurserKit

@Suite struct BillsRowTests {
    private let values = BillsSamples.values

    private func words(_ fields: [String: JSONValue] = [:], place: Int = 0) -> ScheduleWords {
        let rows = ScheduleGroup.list(
            [BillsSamples.schedule(fields)], accounts: BillsSamples.accounts
        ).flatMap(\.rows)
        return ScheduleWords(rows[place], names: BillsSamples.names, values: values)
    }

    private static let transfer: [String: JSONValue] = [
        "id": "t", "counterparty_account_id": "c", "category_path": nil, "payee": nil,
        "amount": "-200.0000",
    ]

    @Test func aTransferIsUnderBothItsAccounts() {
        let groups = ScheduleGroup.list(
            [BillsSamples.schedule(), BillsSamples.schedule(Self.transfer)],
            accounts: BillsSamples.accounts.reversed())
        #expect(groups.map(\.account.name) == ["Everyday Checking", "Rewards Card"])
        #expect(groups[0].rows.count == 2)
        #expect(values.summary(groups[0]) == "2 scheduled · next due Jan 1, 2027")
        #expect(Set(groups.flatMap(\.rows).map(\.id)) == ["a:s1", "a:t", "c:t"])
        let own = words(Self.transfer)
        #expect(own.name == "Transfer to Rewards Card")
        #expect(own.amount == "-$200.00")
        let other = words(Self.transfer, place: 1)
        #expect(other.name == "Transfer from Everyday Checking")
        #expect(other.amount == "$200.00")
        #expect(other.category == "Transfer")
        #expect(groups.flatMap(\.rows).filter(\.paysCard).map(\.id) == ["a:t", "c:t"])
    }

    @Test func aVirtualOrUnknownAccountHasNoGroup() {
        let virtual = BillsSamples.account("v", "All", "assets", "asset", virtual: true)
        let schedules = ["v", "gone"].map { BillsSamples.schedule(["account_id": .string($0)]) }
        #expect(ScheduleGroup.list(schedules, accounts: [virtual]).isEmpty)
        let lost = BillsSamples.schedule(["counterparty_account_id": "gone"])
        let row = ScheduleGroup.list([lost], accounts: BillsSamples.accounts)[0].rows[0]
        #expect(
            ScheduleWords(row, names: BillsSamples.names, values: values).name
                == "Transfer to another account")
    }

    @Test func rowsAreInOrderOfTheirNextDate() {
        let schedules = [("x", JSONValue.null), ("y", "2027-02-01"), ("z", "2027-01-15")].map {
            BillsSamples.schedule(["id": .string($0.0), "next_due": $0.1])
        }
        let group = ScheduleGroup.list(schedules, accounts: BillsSamples.accounts)[0]
        #expect(group.rows.map(\.schedule.id) == ["z", "y", "x"])
        #expect(group.nextDue?.iso == "2027-01-15")
    }

    @Test func aRowIsCalledByItsPayeeThenItsCategoryThenItsAccount() {
        let rent = words()
        #expect(rent.name == "Example Property Co")
        #expect(rent.category == "Rent")
        #expect(rent.repeats == "monthly on the 1")
        #expect(rent.status == "Active")
        #expect(
            rent.spoken
                == "Example Property Co, minus $1,500.00, Rent, monthly on the 1, next due "
                + "Jan 1, 2027, Active")
        #expect(words(["payee": nil]).name == "Rent", "never the memo")
        #expect(words(["payee": nil, "category_path": nil]).name == "Everyday Checking")
        #expect(words(["payee": nil, "category_path": nil]).category == "—")
    }

    @Test func anEstimateSaysSoAndWhereItComesFrom() {
        let average = words(["amount_type": "estimated", "estimate_basis": "rolling_avg_3"])
        #expect(average.amount == "≈ \u{2212}$1,500.00")
        #expect(average.spokenAmount == "estimated minus $1,500.00")
        #expect(average.amountSource == "Estimated from the 3-payment average")
        let balance = words(
            ["amount_type": "estimated", "estimate_basis": "counterparty_balance"])
        #expect(balance.amount == "pays balance")
        let none = words(["amount_type": "estimated", "amount": nil])
        #expect(none.amount == "from history")
        #expect(none.amountSource == "Estimated from history")
        #expect(words().amountSource == nil)
    }

    @Test func thePagesSentences() {
        #expect(values.suggestions(0) == nil)
        #expect(
            values.suggestions(1)
                == "1 suggestion awaits a decision on the Needs attention page.")
        #expect(
            values.suggestions(3)
                == "3 suggestions await a decision on the Needs attention page.")
        #expect(
            values.detected(created: 1, refreshed: 4)
                == "Detection found 1 new suggestion and refreshed 4.")
        #expect(
            ScheduleStatus.paused.emptyWords
                == "No paused scheduled transactions yet — create one, or run detection and "
                + "accept what Purser finds.")
        #expect(ScheduleStatus.all.request.target == "/schedules")
        #expect(ScheduleStatus.active.request.target == "/schedules?status=active")
    }

    // MARK: Occurrences

    private func occurrence(_ fields: [String: JSONValue]) -> OccurrenceWords {
        OccurrenceWords(BillsSamples.occurrence(fields), currency: "USD", values: values)
    }

    @Test func anOccurrenceSaysItsStateAndItsSlot() {
        let late = occurrence(["overdue": true, "date": "2026-12-20"])
        #expect(late.state == "Overdue")
        #expect(late.slot == "slot Dec 18, 2026")
        #expect(late.spoken == "Dec 20, 2026, minus $95.00, slot Dec 18, 2026, overdue")
        #expect(occurrence(["status": "pending", "overdue": true]).state == "Entered")
        #expect(occurrence([:]).state == nil)
        #expect(occurrence([:]).slot == nil)
        let mirrored = OccurrenceWords(
            BillsSamples.occurrence(), currency: "USD", isOtherSide: true, values: values)
        #expect(mirrored.amount == "$95.00")
    }

    @Test(arguments: [
        ("fixed", nil), ("last", nil), ("counterparty_balance", "current balance"),
        ("statement_close", "closed statement"), ("cycle_to_date", "spending so far"),
        ("cycle_projection", "projected statement"), ("statement_average", "average statement"),
        ("same_cycle_last_year", "same statement last year"),
    ])
    func anOccurrenceNamesWhereItsAmountComesFrom(basis: String, words: String?) {
        #expect(occurrence(["basis": .string(basis)]).basis == words)
        #expect(occurrence(["basis": .string(basis), "pinned": true]).basis == "pinned")
    }

    @Test func aStatementNamesItsDayAndItsBalance() {
        let words = occurrence([
            "basis": "statement", "pinned": true, "statement_date": "2026-12-05",
            "statement_balance": "310.2500",
        ])
        #expect(words.basis == "statement · closed Dec 5, 2026")
        #expect(words.basisDetail == "Statement balance $310.25")
        #expect(occurrence(["basis": "statement"]).basis == "statement")
    }

    private static let certainty: JSONValue = [
        "status": "estimated", "amount_estimated": true, "date_estimated": false,
        "amount": [
            "state": "estimated", "source": "rolling_avg_3", "as_of": "2026-12-24",
            "evidence_value": "-90.0000",
        ],
        "date": ["state": "confirmed", "source": "recurrence_rule", "note": "From the lease"],
        "original": [
            "amount": "-95.0000", "amount_basis": "statement_cycle", "date": "2027-01-04",
            "date_basis": "recurrence_rule", "as_of": "2026-12-01T09:30:00Z",
            "backfilled": false,
            "window": ["from": "2026-09-01", "to": nil, "count": 3],
        ],
        "actual": [
            "status": "posted", "date": "2027-01-05", "amount": "-96.0000",
            "transaction_id": "x", "match_id": "m", "match_state": "accepted",
            "variance": ["amount": "-1.0000", "days": 1],
        ],
    ]

    @Test func anEstimateIsHeardAsEstimated() {
        let words = occurrence(["certainty": Self.certainty])
        #expect(words.amount == "≈ \u{2212}$95.00")
        #expect(words.certainty == "Estimate · amount estimated")
        #expect(
            words.spoken
                == "Dec 18, 2026, estimated minus $95.00, Estimate · amount estimated")
    }

    @Test func theDetailsSayWhereEachValueComesFromInWords() {
        let certainty: Certainty = BillsSamples.decode(Self.certainty)
        let lines = values.details(certainty, currency: "USD").map {
            // The system puts a narrow space before AM and PM.
            $0.replacing("\u{202F}", with: " ")
        }
        #expect(
            lines == [
                "Amount: estimated · 3-payment average · as of Dec 24, 2026. Evidence was "
                    + "recorded against -$90.00; the current value is estimated.",
                "Date: confirmed · the schedule's repeat rule · as of not recorded. From the "
                    + "lease",
                "Original estimate: -$95.00 on Jan 4, 2027 · the card's statement cycle · "
                    + "captured Dec 1, 2026 at 9:30 AM",
                "Observation window: Sep 1, 2026 to none (3 observations).",
                "Linked posted transaction: -$96.00 on Jan 5, 2027. Difference from original: "
                    + "-$1.00; 1 day (positive means later).",
            ])
    }

    /// Under the receiving account the row reads the other way round, and so does its preview.
    @Test func theDetailsOfTheOtherSideHaveItsSigns() {
        let certainty: Certainty = BillsSamples.decode(Self.certainty)
        let lines = values.details(certainty, currency: "USD", isOtherSide: true)
        #expect(lines[0].contains("recorded against $90.00;"))
        #expect(lines[2].hasPrefix("Original estimate: $95.00 on"))
        #expect(lines[4].contains("transaction: $96.00 on"))
        #expect(lines[4].contains("from original: +$1.00;"))
    }

    // MARK: An occurrence's forms

    @Test func anOverrideSendsOnlyWhatChanged() {
        var form = OccurrenceOverride(BillsSamples.occurrence())
        #expect(form.request == nil)
        form.amount = Money("-95")
        #expect(form.request == nil, "the same amount, written shorter")
        form.amount = nil
        #expect(form.request == nil, "an empty amount is no change")
        form.date = LedgerDay("2026-12-19")!
        #expect(form.request?.sent == ["date": "2026-12-19"])
        form.amount = Money("-99.50")
        #expect(form.request?.sent == ["date": "2026-12-19", "amount": "-99.50"])
        #expect(form.request?.method == "PATCH")
        #expect(form.request?.path == "/transactions/t1")
    }

    @Test func aStatementNeedsItsBalance() {
        var form = StatementForm(BillsSamples.occurrence())
        #expect(form.request == nil)
        form.balance = Money("310.25")
        #expect(
            form.request?.sent == ["transaction_id": "t1", "statement_balance": "310.25"])
        form.closed = LedgerDay("2026-12-05")
        form.minimumDue = Money("35.00")
        #expect(form.request?.sent["statement_date"] == "2026-12-05")
        #expect(form.request?.sent["minimum_due"] == "35.00")
    }

    @Test func evidenceIsAboutOneDimension() {
        var form = EvidenceForm(BillsSamples.occurrence(), today: BillsSamples.today)
        form.note = "  "
        #expect(form.request == nil)
        form.note = "The landlord's letter"
        form.date = LedgerDay("2026-12-20")
        form.state = "confirmed"
        #expect(
            form.request?.sent == [
                "amount": [
                    "state": "confirmed", "source": "user", "as_of": "2026-12-14",
                    "note": "The landlord's letter",
                ]
            ], "the date is not this dimension's")
        form.dimension = .date
        #expect(form.request?.sent["date"]?["value"] == "2026-12-20")
        #expect(form.request?.path == "/schedules/instances/t1/certainty")
    }

    @Test func evidenceUnderTheOtherAccountIsSentFromTheSchedules() {
        var form = EvidenceForm(
            BillsSamples.occurrence(["amount": "-500.0000"]), today: BillsSamples.today,
            isOtherSide: true)
        form.note = "The transfer's letter"
        form.amount = Money("500")
        #expect(form.request?.sent["amount"]?["value"] == "-500")
    }
}
