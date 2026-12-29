import Foundation
import PurserAPI
import Testing

@testable import PurserKit

extension AttentionSuites {
    /// Late bills and unmatched entries.
    @MainActor @Suite struct AttentionBillTests {
        /// The first late bill has a bank feed, the second is of a series, the others are neither.
        private func bills(_ bench: AttentionBench) throws -> [AttentionItem] {
            try bench.group("late_bills").items
        }

        @Test func aLateBillIsFoundAndLinked() async throws {
            let bench = await AttentionBench()
            let bill = try #require(bills(bench).first)
            #expect(bill.buttonTitles == ["Find Payment…", "Change Expected Date"])
            #expect(
                bill.menuTitles == [
                    "Cancel Planned Payment…", "Remind Me Tomorrow", "Open in Register",
                ])
            #expect(bill.defaultButton?.action == .find)
            let find = try #require(bench.model.findModel(bill.id))
            #expect(find.title == "Find Payment: \(bill.title)")
            await find.read()
            #expect(!find.isReading && find.problem == nil)
            #expect(find.summary.contains("the dates Purser checks on its own"))
            #expect(find.canSearchMore && !find.candidates.isEmpty)
            #expect(find.selection == nil, "none has the same amount, so Return links nothing")
            #expect(find.comparison == nil)
            find.selection = find.candidates.first?.id
            let comparison = try #require(find.comparison)
            #expect(comparison.sides.map(\.name) == ["Expected", "Bank"])
            #expect(
                comparison.difference.hasPrefix("Differs by"))

            try await bench.model.link(bill.id, to: #require(find.selection))
            #expect(bench.last?.call == "POST /expected/\(bill.server)/link")
            #expect(bench.last?.body.text("posted_id") == find.selection)
            let done = try bench.now(bill)
            #expect(done.status == "\(bill.title) is linked to its bank transaction.")
            #expect(!done.canUndo, "no call takes a link back exactly")
            let next = try bills(bench)[1]
            #expect(bench.model.openID == next.id)
        }

        /// The bank can report either side of a transfer, and its difference is from that side.
        @Test(arguments: [
            ("500.0000", "0.0000", "$500.00", "Same amount"),
            ("501.2500", "1.2500", "$500.00", "Differs by +$1.25"),
            ("-500.0000", "0.0000", "-$500.00", "Same amount"),
        ])
        func aTransferIsComparedFromTheBankRowsSide(
            amount: String, difference: String, expected: String, words: String
        ) async throws {
            let bench = await AttentionBench()
            let item = try #require(bills(bench).first)
            let bill = try #require(bench.model.bill(item.id))
            let row = try Coding.decoder.decode(
                JSONValue.self, from: Coding.encoder.encode(bill.row)
            ).with(["flow": "transfer", "amount": "-500.0000"])
            let read = try bench.server.answer("/expected/\(item.server)")
            let found = try bench.server.answer("/expected/\(item.server)/candidates")
            let candidate = try #require(found.list("rows").first)
            bench.backend.answer("/expected/{id}") { _ in
                try .synthetic(
                    read.with([
                        "flow": "transfer", "amount": "-500.0000", "account_name": "Checking",
                        "counterparty_name": "Savings",
                    ]))
            }
            bench.backend.answer("/expected/{id}/candidates") { _ in
                try .synthetic(
                    found.with([
                        "rows": [
                            candidate.with([
                                "amount": .string(amount), "account_name": "Savings",
                                "amount_difference": .string(difference),
                            ])
                        ]
                    ]))
            }
            let find = FindPaymentModel(
                bill: Bill(
                    row: try Coding.decoder.decode(
                        Components.Schemas.UnmatchedOut.self, from: Coding.encoder.encode(row)),
                    isEntry: false), client: PurserClient(bench.backend),
                words: bench.model.words(on: "assets.checking"), accountName: "Checking")
            await find.read()
            find.selection = find.candidates.first?.id
            let comparison = try #require(find.comparison)
            #expect(comparison.sides[0].amount == expected)
            #expect(comparison.sides[0].isNegative == expected.hasPrefix("-"))
            #expect(comparison.sides[0].text.hasSuffix("Checking and Savings"))
            #expect(comparison.difference.hasPrefix(words))
        }

        @Test func aLateBillsScheduleIsEdited() async throws {
            let bench = await AttentionBench()
            let bill = try #require(
                bills(bench).first { $0.menuTitles.contains("Edit Schedule…") })
            let id = try #require(bench.model.schedule(of: bill.id))
            let today = try #require(LedgerDay("2026-12-26"))
            var (form, categories) = try await bench.model.scheduleForm(id, today: today)
            #expect(form.existing?.id == id && form.missing == nil && !categories.isEmpty)
            #expect(form.accountName == "Checking")
            form.memo = "Paid by hand"
            try await bench.model.save(form)
            #expect(bench.last?.call == "PATCH /schedules/\(id)")
            #expect(bench.last?.body.text("memo") == "Paid by hand")
        }

        @Test func searchingMoreDatesAsksForThem() async throws {
            let bench = await AttentionBench()
            let bill = try #require(bills(bench).first)
            let recorded = try bench.server.answer("/expected/\(bill.server)/candidates")
            bench.backend.answer("/expected/{id}/candidates") { request in
                guard request.value("days") == "30" else { return try .synthetic(recorded) }
                return try .synthetic(recorded.with(["days": 30, "wider_days": nil]))
            }
            let find = try #require(bench.model.findModel(bill.id))
            await find.read()
            await find.searchMore()
            #expect(!find.canSearchMore && find.summary.contains("within 30 days"))
        }

        @Test func aBillWithNoBankFeedIsMarkedPaid() async throws {
            let bench = await AttentionBench()
            let bill = try bills(bench)[2]
            #expect(
                bill.buttonTitles.first == "Mark Paid…" && bill.defaultButton?.action == .settle)
            let payment = try #require(bench.model.payment(bill.id))
            #expect(payment.title == "Mark Paid: \(bill.title)")
            #expect(payment.note.contains("No bank feeds this account"))
            let planned = try #require(payment.amount)
            #expect(!planned.isNegative)
            let day = try #require(LedgerDay("2026-12-20"))
            try await bench.model.settle(bill.id, amount: #require(Money("20.50")), on: day)
            #expect(bench.last?.call == "POST /expected/\(bill.server)/settle")
            #expect(bench.last?.body == ["amount": "-20.50", "date": "2026-12-20"])
            #expect(
                try bench.now(bill).status == "\(bill.title) is recorded: -$20.50 on Dec 20, 2026.")
        }

        /// Without a planned amount nothing says which way the money goes, so nothing is sent.
        @Test func aBillWithoutAnAmountIsNeverRecordedAsADeposit() async throws {
            let bench = await AttentionBench { backend in
                guard let known = backend.handler(of: "/matching/unmatched") else { return }
                backend.answer("/matching/unmatched") { request in
                    let rows = try known(request).decode(JSONValue.self).elements
                    return try .synthetic(.array(rows.map { $0.with(["amount": nil]) }))
                }
            }
            let bill = try bills(bench)[2]
            let sent = bench.last?.call
            let day = try #require(LedgerDay("2026-12-20"))
            await #expect(throws: RowProblem.self) {
                try await bench.model.settle(bill.id, amount: #require(Money("20.50")), on: day)
            }
            #expect(bench.last?.call == sent)
        }

        @Test func theExpectedDateChanges() async throws {
            let bench = await AttentionBench()
            let bill = try bills(bench)[1]
            let menu = try #require(bill.buttons.first { $0.action == .menu })
            #expect(
                menu.choices.map(\.title) == [
                    "Today (Dec 26, 2026)", "Tomorrow (Dec 27, 2026)", "In One Week (Jan 2, 2027)",
                    "Choose Date…",
                ])
            #expect(menu.isDefault == false)
            #expect(
                bench.model.dateNote(bill.id)?.hasSuffix("The rest of the series keeps its dates.")
                    == true)
            try await bench.press("In One Week", on: bill)
            #expect(bench.last?.call == "POST /expected/\(bill.server)/reschedule")
            #expect(bench.last?.body == ["date": "2027-01-02"])
            #expect(try bench.now(bill).status == "\(bill.title) is now expected Jan 2, 2027.")
        }

        @Test func aPaymentIsSkippedOrCancelledAfterAQuestion() async throws {
            let bench = await AttentionBench()
            let all = try bills(bench)
            let ofSeries = try #require(await bench.model.skipQuestion(all[1].id))
            #expect(ofSeries.question.hasPrefix("Skip \(all[1].title), -$"))
            #expect(ofSeries.action == "Skip Payment")
            #expect(all[1].menuTitles.contains("Edit Schedule…"))
            let single = try #require(await bench.model.skipQuestion(all[2].id))
            #expect(single.question.hasPrefix("Cancel \(all[2].title), -$"))
            #expect(single.detail == "It will not be expected again.")
            try await bench.model.skip(all[1].id)
            #expect(bench.last?.call == "POST /expected/\(all[1].server)/skip")
            #expect(try bench.now(all[1]).status == "\(all[1].title) is skipped.")
            try await bench.model.skip(all[2].id)
            #expect(try bench.now(all[2]).status == "\(all[2].title) is cancelled.")
        }

        @Test func aReminderComesTomorrow() async throws {
            let bench = await AttentionBench()
            let bill = try bills(bench)[2]
            try await bench.press("Remind Me Tomorrow", on: bill)
            #expect(bench.last?.call == "POST /expected/\(bill.server)/remind")
            let status = try #require(bench.now(bill).status)
            #expect(status.hasPrefix("You will see \(bill.title) again tomorrow (Dec "))
        }

        @Test func aRowDecidedSomewhereElseSaysHow() async throws {
            let bench = await AttentionBench(.elsewhere)
            let bill = try bills(bench)[2]
            await #expect(throws: CancellationError.self) { try await bench.model.skip(bill.id) }
            let done = try bench.now(bill)
            #expect(done.status?.contains(bill.title) == true && done.problem == nil)
            #expect(done.buttons.isEmpty && !done.canUndo)
            await eventually("the list reads again") {
                bench.model.rows.value?.contains { $0.transactionId == bill.server } == false
            }
        }

        @Test func anUnmatchedEntryIsNeverPaidFromItsItem() async throws {
            let bench = await AttentionBench()
            let entry = try bench.item("Geico", in: "unmatched_entries")
            #expect(entry.buttonTitles == ["Find Transaction…", "Edit Entry"])
            #expect(entry.menu.isEmpty && entry.defaultButton?.action == .find)
            #expect(entry.amount?.text == "-$450.00")
            guard case .row(let account, let transaction)? = entry.place else {
                Issue.record("it has a row")
                return
            }
            #expect(transaction == entry.server && !account.isEmpty)
        }

        @Test func aLateBillOpensItsRow() async throws {
            let bench = await AttentionBench()
            for bill in try bills(bench) {
                guard case .row(_, bill.server)? = bill.place else {
                    Issue.record("\(bill.title) has no row")
                    continue
                }
            }
        }

        @Test func aLinkThatBringsBankTextOffersIt() async throws {
            let bench = await AttentionBench()
            let bill = try bills(bench)[1]
            let answer = try bench.server.answer("POST /expected/reschedule").with([
                "bank_text": ["schedule_id": "s", "accepted": false, "offer": "BANK PMT"]
            ])
            bench.backend.answer("/expected/{id}/{verb}") { _ in try .synthetic(answer) }
            try await bench.model.link(bill.id, to: "any")
            #expect(try bench.now(bill).followUp?.text == "BANK PMT")
            #expect(bench.model.openID == bill.id || bench.model.open?.status == nil)
            try await bench.press("Add", on: bill)
            #expect(bench.last?.body == ["add_payee_match_text": "BANK PMT"])
        }
    }
}
