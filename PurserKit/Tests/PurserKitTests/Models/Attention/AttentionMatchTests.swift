import Foundation
import Testing

@testable import PurserKit

extension AttentionSuites {
    /// Matches: confirming, refusing, what that leaves to answer, and taking it back.
    @MainActor @Suite struct AttentionMatchTests {
        @Test func aMatchIsConfirmedAndTheNextOpens() async throws {
            let bench = await AttentionBench()
            let match = try bench.item("PowerCo")
            bench.model.open(match.id)
            #expect(match.buttonTitles == ["Confirm Match", "Not This One"])
            #expect(match.badges.map(\.text) == ["Price changed"])
            #expect(
                match.texts.contains(
                    "The amount changed: the bank posted a different amount than expected."))
            let count = bench.model.count(.attention)
            try await bench.press("Confirm Match", on: match)
            #expect(bench.last?.call == "POST /suggestions/\(match.server)/decide")
            #expect(bench.last?.body == ["decision": "accept", "reject_scope": "exact"])

            // It stays where it was, with its question open.
            var done = try bench.now(match)
            #expect(done.status == "Confirmed." && done.canUndo && done.buttons.isEmpty)
            #expect(done.followUp?.question == "Change PowerCo from -$180.00 to -$95.00?")
            #expect(done.defaultButton?.title == "No Thanks")
            #expect(bench.model.openID == match.id)
            await eventually("the count follows") { bench.model.count(.attention) == count - 1 }
            #expect(try bench.group("payment_variations").items.first?.id == match.id)

            try await bench.press("Update the Schedule", on: match)
            #expect(bench.last?.call.hasPrefix("PATCH /schedules/") == true)
            #expect(bench.last?.body == ["amount": "-95.0000"])
            done = try bench.now(match)
            #expect(done.followUp == nil && done.texts == ["PowerCo is now -$95.00."])
            #expect(bench.model.open?.title == "Example Payroll")
        }

        /// The accounts as they are, with this currency for the one that `path` names, or for all.
        private func bench(_ currency: String, on path: String? = nil) async -> AttentionBench {
            await AttentionBench(change: { backend in
                guard let accounts = backend.handler(of: "/accounts") else { return }
                backend.answer("/accounts") { request in
                    let read = try accounts(request).decode(JSONValue.self)
                    return try .synthetic(
                        .array(
                            read.elements.map {
                                path == nil || $0.text("path") == path || $0.text("id") == path
                                    ? $0.with(["currency": .string(currency)]) : $0
                            }))
                }
            })
        }

        @Test func aNewPriceIsInItsAccountsCurrency() async throws {
            let bench = await bench("EUR")
            let match = try bench.item("PowerCo")
            try await bench.press("Confirm Match", on: match)
            #expect(
                try bench.now(match).followUp?.question
                    == "Change PowerCo from -€180.00 to -€95.00?")
            try await bench.press("Update the Schedule", on: match)
            #expect(try bench.now(match).texts == ["PowerCo is now -€95.00."])
        }

        @Test func aHeadlineIsInItsAccountsCurrency() async throws {
            func title(_ bench: AttentionBench, _ draft: JSONValue, _ kind: String) throws
                -> String
            {
                let card = try Coding.decoder.decode(
                    Suggestion.self,
                    from: Coding.encoder.encode(
                        [
                            "id": "s", "kind": .string(kind), "source": "detector",
                            "headline": "Example Gym -11.99 from 2026-12-13", "draft": draft,
                            "evidence_summary": [:], "seen_count": 1,
                        ] as JSONValue))
                return kind == "match"
                    ? bench.model.matchItem(card, "x").title : bench.model.item(card, "x").title
            }
            let mixed = await bench("EUR", on: "assets.savings")
            let savings: JSONValue = ["account": "assets.savings"]
            let shown = "Example Gym -€11.99 from Dec 13, 2026"
            #expect(try title(mixed, savings, "schedule") == shown)
            #expect(try title(mixed, savings, "match") == shown)
            // Two currencies, and no account to say which.
            #expect(
                try title(mixed, [:], "schedule") == "Example Gym -11.99 from Dec 13, 2026")
            #expect(try title(await bench("EUR"), [:], "match") == shown)
        }

        @Test func returnAlwaysAnswersNoThanks() async throws {
            let bench = await AttentionBench()
            let match = try bench.item("PowerCo")
            bench.model.open(match.id)
            for _ in 0..<2 {
                let button = try #require(bench.model.open?.defaultButton)
                try await bench.model.perform(button.action, on: match.id)
            }
            #expect(bench.server.writes.count == 1, "the schedule is as it was")
            #expect(bench.model.open?.title == "Example Payroll")
        }

        @Test func aConfirmedMatchIsTakenBack() async throws {
            let bench = await AttentionBench()
            let match = try bench.item("PowerCo")
            let count = bench.model.count(.attention)
            try await bench.press("Confirm Match", on: match)
            await eventually("counts") { bench.model.count(.attention) == count - 1 }
            try await bench.model.perform(.undo, on: match.id)
            #expect(bench.last?.call == "POST /suggestions/\(match.server)/undo")
            await bench.settled()
            let back = try bench.now(match)
            #expect(back.status == nil && back.buttonTitles == match.buttonTitles)
            #expect(bench.model.openID == match.id)
            await eventually("counts") { bench.model.count(.attention) == count }
        }

        @Test func notThisOneComesBackAsTheSameItemWithItsNewCard() async throws {
            let bench = await AttentionBench()
            let match = try bench.item("PowerCo")
            bench.model.open(match.id)
            try await bench.press("Not This One", on: match)
            #expect(bench.last?.body == ["decision": "reject", "reject_scope": "exact"])
            #expect(try bench.now(match).status == "Not this one.")
            #expect(bench.model.open?.title == "Example Payroll")
            try await bench.model.perform(.undo, on: match.id)
            await bench.settled()
            await eventually("the server's new card") {
                bench.model.card(match.id).map { $0.id != match.server } ?? false
            }
            try await bench.press("Confirm Match", on: match)
            #expect(bench.last?.call != "POST /suggestions/\(match.server)/decide")
            #expect(try bench.now(match).status == "Confirmed.")
        }

        @Test func theRightOneIsPickedAfterNotThisOne() async throws {
            let bench = await AttentionBench()
            let match = try bench.item("Cedar Workshops")
            try await bench.press("Not This One", on: match)
            await eventually("the card leaves the list") {
                !bench.model.allCards.contains { $0.id == match.server }
            }
            #expect(try bench.now(match).buttonTitles == ["Pick the Right One…"])
            let picker = try #require(bench.model.pickModel(match.id))
            bench.backend.answer("/transactions") { request in
                #expect(
                    request.query.filter { $0.name == "status" }.map(\.value) == [
                        "posted", "pending",
                    ])
                #expect(
                    request.value("start") == "2026-12-17" && request.value("end") == "2027-01-06")
                #expect(request.value("account") == "assets.checking")
                let row: JSONValue = [
                    "id": "plain", "date": "2026-12-24", "amount": "-60.0000", "payee": "Cedar",
                    "description": "CDR 0041", "schedule_id": nil, "securities_trade": false,
                    "value_change": false, "starting_balance": false,
                ]
                return try .synthetic([
                    "items": [
                        row, row.with(["id": "planned", "schedule_id": "s"]),
                        row.with(["id": "trade", "securities_trade": true]),
                    ]
                ])
            }
            await picker.read()
            #expect(picker.candidates.map(\.id) == ["plain"], "only plain bank transactions")
            #expect(picker.candidates.first?.difference == "$4.00 less · 3 days early")
            try await bench.model.pick("plain", for: match.id)
            #expect(bench.last?.call == "POST /matching/match")
            #expect(bench.last?.body["posted_id"] == "plain")
            let done = try bench.now(match)
            #expect(done.status == "Matched to the transaction you picked." && !done.canUndo)
        }

        @Test func aConfirmedMatchOffersItsBankText() async throws {
            let bench = await AttentionBench()
            let match = try bench.item("Cedar Workshops")
            #expect(match.badges.map(\.text) == ["Check bank text"])
            #expect(
                match.texts.contains(
                    "Purser isn't sure this is Cedar Workshops. The bank's text doesn't name it the "
                        + "same way."))
            try await bench.press("Confirm Match", on: match)
            let offer = try #require(bench.now(match).followUp)
            #expect(offer.question == "Also match this bank text next time" && offer.text == "CDR")
            try await bench.model.addBankText(" CDR 00 ", on: match.id)
            #expect(bench.last?.body == ["add_payee_match_text": "CDR 00"])
            #expect(
                try bench.now(match).texts == [
                    "Cedar Workshops now also matches the bank text CDR 00."
                ]
            )
        }

        @Test func anAmountOfferIsAnsweredInOneStep() async throws {
            let bench = await AttentionBench()
            let match = try bench.item("PowerCo")
            let answer: JSONValue = [
                "amount_match_offer": [
                    "schedule_id": "s", "confirmed": 3, "suggested_percent": "10",
                ]
            ]
            bench.backend.answer("/suggestions/{id}/decide") { _ in try .synthetic(answer) }
            try await bench.press("Confirm Match", on: match)
            let offer = try #require(bench.now(match).followUp)
            #expect(offer.question == "Confirm PowerCo automatically from now on?")
            #expect(offer.buttons.map(\.title) == ["Within 10%", "Any Amount", "No Thanks"])
            try await bench.press("Within 10%", on: match)
            #expect(bench.last?.body == ["amount_match": "within", "within_percent": "10"])
            #expect(
                try bench.now(match).texts
                    == ["PowerCo is now confirmed automatically within 10%."])
        }

        @Test func smallDifferencesAreConfirmedTogetherAndTakenBack() async throws {
            let bench = await AttentionBench()
            #expect(try bench.group("payment_variations").bulkCount == 2)
            let count = bench.model.count(.attention)
            let done = try await bench.model.confirmSmall("payment_variations")
            #expect(done.count == 2)
            let names = done.compactMap { bench.model.item($0)?.title }
            #expect(names == ["Birch Music School", "Example Consulting"])
            await eventually("counts") { bench.model.count(.attention) == count - 2 }
            #expect(try bench.group("payment_variations").bulkCount == 0)
            for id in done { try await bench.model.perform(.undo, on: id) }
            await bench.settled()
            await eventually("counts") { bench.model.count(.attention) == count }
            #expect(try bench.group("payment_variations").bulkCount == 2)
        }

        @Test func whatCouldNotBeConfirmedIsSaidOnTheGroup() async throws {
            let bench = await AttentionBench()
            bench.backend.answer("/suggestions/{id}/decide") { _ in
                throw SyntheticRefusal(status: 500, sentence: "The ledger is busy.")
            }
            #expect(try await bench.model.confirmSmall("payment_variations").isEmpty)
            #expect(
                try bench.group("payment_variations").problem
                    == "2 could not be confirmed: The ledger is busy.")
        }

        @Test func aMatchShowsWhatItWillBeRecordedAs() async throws {
            let bench = await AttentionBench()
            let proposed = try #require(bench.model.proposed.value)
            #expect(!proposed.isEmpty)
            let shown = try bench.group("payment_variations").items.filter { item in
                item.tables.contains { $0.title?.hasPrefix("Recorded as") == true }
                    || item.texts.contains { $0.hasPrefix("Recorded as") }
            }
            #expect(!shown.isEmpty)
        }

        // MARK: Two that compete

        @Test func competingMatchesTakeDistinctBankRowsAndAreTakenBackTogether() async throws {
            let bench = await AttentionBench()
            let pair = try bench.item("North Utility & North Electric")
            #expect(pair.badges.map(\.text) == ["2 possible pairings"])
            #expect(!bench.model.items.contains { $0.title == "North Electric" })
            #expect(pair.defaultButton == nil, "nothing is chosen yet")
            let entries = try #require(pair.pairing?.entries)
            #expect(
                entries.map(\.label)
                    == [
                        "Bank transaction for North Utility", "Bank transaction for North Electric",
                    ])
            #expect(entries[0].choices.count == 2 && entries[0].chosen == nil)

            try await bench.model.perform(.choose(entry: 0, bank: 1), on: pair.id)
            let chosen = try #require(bench.now(pair).pairing?.entries)
            #expect(chosen.map(\.chosen) == [1, 0] && chosen[0].difference == "Same amount")
            try await bench.press("Confirm Both", on: pair)
            #expect(bench.last?.call == "POST /matching/confirm-proposals")
            #expect(bench.last?.body["swapped"] == true)
            #expect(bench.last?.body.list("suggestion_ids").count == 2)
            #expect(try bench.now(pair).status == "Both matches confirmed.")

            try await bench.model.perform(.undo, on: pair.id)
            #expect(bench.last?.call == "POST /matching/undo-proposals")
            #expect(bench.last?.body.list("match_ids").count == 2)
            await bench.settled()
            await eventually("the pair is back") { bench.model.item(pair.id)?.status == nil }
        }

        @Test func aPairCanBeReviewedOneByOne() async throws {
            let bench = await AttentionBench()
            let pair = try bench.item("North Utility & North Electric")
            try await bench.press("Review Matches Individually", on: pair)
            #expect(bench.model.item(pair.id) == nil)
            #expect(bench.model.open?.title == "North Utility")
            #expect(try bench.item("North Electric").badges.map(\.text) == ["Competing match"])
            #expect(bench.server.writes.isEmpty)
        }

        @Test func aComparisonThatCouldNotBeReadIsRetried() async throws {
            let bench = await AttentionBench { backend in
                backend.answer("/matching/competing-proposal/{id}") { _ in
                    throw SyntheticRefusal(status: 500, sentence: "Not now.")
                }
            }
            let match = try bench.item("North Utility")
            #expect(match.texts.last == "Could not look up competing matches. Not now.")
            bench.backend.answer("/matching/competing-proposal/{id}", with: bench.server.competitor)
            try await bench.press("Retry Comparison", on: match)
            await eventually("the pair") {
                bench.model.items.contains { $0.title == "North Utility & North Electric" }
            }
        }
    }
}
