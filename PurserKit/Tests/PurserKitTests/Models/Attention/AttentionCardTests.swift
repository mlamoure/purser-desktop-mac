import Foundation
import Testing

@testable import PurserKit

extension AttentionSuites {
    /// Transfers, split entries, recommendations, and the types that are not suggestions.
    @MainActor @Suite struct AttentionCardTests {
        // MARK: Transfers

        @Test func aPossibleTransferIsLinkedWithItsRule() async throws {
            let bench = await AttentionBench()
            let card = try bench.item("Possible transfer")
            #expect(card.buttonTitles == ["Link as Transfer…"])
            #expect(
                card.menuTitles == [
                    "Snooze 30 Days", "Not a Transfer", "Open in Checking", "Open in Savings",
                ])
            #expect(card.comparison?.sides.count == 2)
            let sheet = try #require(bench.model.linkModel(card.id))
            await sheet.read()
            #expect(sheet.offersRule && !sheet.makesRule && sheet.problem == nil)
            sheet.makesRule = true
            #expect(sheet.ruleLines.first?.hasPrefix("Link transfers between") == true)
            try await bench.model.link(card.id, options: sheet.options)
            #expect(bench.last?.call == "POST /suggestions/\(card.server)/decide")
            #expect(bench.last?.body.flag("create_rule") == true)
            #expect(bench.last?.body.flag("link_earlier") == false)
            let done = try bench.now(card)
            #expect(done.status == "Linked as one transfer." && !done.canUndo)
        }

        @Test func aTransferIsRefusedOrSnoozedWithoutUndo() async throws {
            for (title, status) in [
                ("Not a Transfer", "Rejected. Purser remembers it."),
                ("Snooze 30 Days", "Snoozed for 30 days."),
            ] {
                let bench = await AttentionBench()
                let card = try bench.item("Possible transfer")
                try await bench.press(title, on: card)
                #expect(try bench.now(card).status == status)
                #expect(try !bench.now(card).canUndo)
            }
        }

        @Test func aBankRowIsMatchedToItsSplitEntry() async throws {
            let bench = await AttentionBench()
            let cards = try bench.group("possible_transfers").items
            let card = try #require(cards.first { $0.title != "Possible transfer" })
            #expect(card.buttonTitles == ["Match to the Split Entry…", "Not This One"])
            // Refusing it is taken back exactly; matching it is not.
            try await bench.press("Not This One", on: card)
            #expect(try bench.now(card).canUndo)
            try await bench.model.perform(.undo, on: card.id)
            await eventually("it is back") { bench.model.item(card.id)?.status == nil }
            await bench.settled()
            try await bench.model.link(card.id, options: LinkOptions())
            let done = try bench.now(card)
            #expect(done.status == "Matched to the split entry." && !done.canUndo)
        }

        /// The answer to the read after the decision can arrive after the undo.
        @Test func anUndoneItemStaysWhileOldAnswersArrive() async throws {
            let bench = await AttentionBench()
            let cards = try bench.group("possible_transfers").items
            let card = try #require(cards.first { $0.title != "Possible transfer" })
            try await bench.press("Not This One", on: card)
            try await bench.model.perform(.undo, on: card.id)
            await bench.settled()
            #expect(try bench.now(card).buttonTitles == card.buttonTitles)

            let server = bench.server
            bench.backend.answer("/suggestions") { request in
                let all = try server.suggestions(request).decode(JSONValue.self).elements
                return try .synthetic(.array(all.filter { $0.text("id") != card.server }))
            }
            bench.reads.refresh("/suggestions")
            await eventually("an old answer") { bench.model.item(card.id)?.isBusy != false }
            #expect(try bench.now(card).status == nil)
            bench.backend.answer("/suggestions", with: server.suggestions)
            bench.reads.refresh("/suggestions")
            await eventually("the server's list") { bench.model.item(card.id)?.isBusy == false }
        }

        @Test func splitEntriesNameWhatTheyMerge() async throws {
            let bench = await AttentionBench()
            let item = try bench.only("split_entries")
            #expect(item.buttonTitles == ["Review…", "Open in Register"])
            let table = try #require(item.tables.first)
            #expect(table.rows.first?.first == "Bank transaction" && table.rows.count > 1)
            let merge = try #require(bench.model.merge(item.id))
            #expect(merge.entries.count == table.rows.count - 1 && !merge.account.isEmpty)
            #expect(item.links.contains(merge.row))
        }

        // MARK: Recommendations

        @Test func aRecommendedScheduleIsCreated() async throws {
            let bench = await AttentionBench()
            let card = try bench.item("Spotify")
            #expect(
                card.buttonTitles
                    == ["Create Scheduled Transaction", "Edit First…", "Show Evidence"])
            #expect(
                card.menuTitles
                    == ["Snooze 30 Days", "Reject This One", "Never for This Payee…"])
            try await bench.press("Show Evidence", on: card)
            await eventually("the evidence") {
                bench.model.item(card.id)?.tables.contains {
                    $0.title?.hasSuffix("vidence") == true
                }
                    == true
            }
            #expect(try bench.now(card).tables.first?.rows.count == 4)
            try await bench.press("Hide Evidence", on: card)
            #expect(try bench.now(card).tables.isEmpty)
            try await bench.press("Create Scheduled Transaction", on: card)
            #expect(bench.last?.body == ["decision": "accept", "reject_scope": "exact"])
            #expect(try bench.now(card).status == "Scheduled transaction created.")
        }

        @Test func oneIsRejectedForItselfOrForItsPayee() async throws {
            let bench = await AttentionBench()
            let cards = try bench.group("recommended_schedules").items
            try await bench.press("Reject This One", on: cards[0])
            #expect(bench.last?.body == ["decision": "reject", "reject_scope": "exact"])
            try await bench.press("Never for This Payee…", on: cards[1])
            #expect(bench.last?.body == ["decision": "reject", "reject_scope": "counterparty"])
            #expect(try bench.now(cards[1]).status == "Rejected. Purser remembers it.")
        }

        @Test func recommendationsAreDismissedTogetherByTheirCount() async throws {
            let bench = await AttentionBench()
            let group = try bench.group("recommended_schedules")
            #expect(group.canDismissAll)
            let question = try #require(bench.model.dismissAllQuestion(group.id))
            #expect(question.question.contains("3"))
            await #expect(throws: PurserError.self) {
                try await bench.model.dismissAll(group.id, count: 2)
            }
            #expect(
                try bench.group(group.id).problem
                    == "The list changed since this page loaded. Check it and dismiss again.")
            try await bench.model.dismissAll(group.id, count: 3)
            #expect(bench.last?.call == "POST /attention/dismiss")
            #expect(bench.last?.body.number("confirm_count") == 3)
            await eventually("they leave") {
                bench.model.groups.first { $0.id == group.id }?.items.isEmpty == true
            }
            #expect(try bench.group(group.id).status == "Dismissed 3.")
            #expect(try !bench.group("late_bills").canDismissAll)
        }

        @Test func aSplitIsMadeAsSuggested() async throws {
            let bench = await AttentionBench()
            let cards = try bench.group("category_rules").items
            let card = try #require(cards.first { $0.title.hasPrefix("Split ") })
            #expect(card.buttonTitles == ["Split Like This", "Edit First…"])
            #expect((card.tables.first?.rows.count ?? 0) > 1)
            try await bench.press("Split Like This", on: card)
            #expect(try bench.now(card).status == "Split as suggested.")
        }

        @Test func aTradeRuleIsCreatedAsADraftThenActivated() async throws {
            let bench = await AttentionBench()
            let cards = try bench.group("category_rules").items
            let card = try #require(cards.first { $0.title.hasPrefix("Securities trades on") })
            bench.model.open(card.id)
            try await bench.press("Create Draft Rule", on: card)
            var done = try bench.now(card)
            #expect(done.followUp?.buttons.map(\.title) == ["Activate", "Leave as Draft"])
            #expect(done.defaultButton?.title == "Leave as Draft")
            try await bench.press("Activate", on: card)
            #expect(bench.last?.call.hasSuffix("/state") == true)
            #expect(bench.last?.body == ["state": "active"])
            done = try bench.now(card)
            #expect(done.texts == ["The rule is active."] && done.followUp == nil)
        }

        // MARK: The other types

        @Test func otherUncategorizedIsSnoozedAndBroughtBack() async throws {
            for (title, status) in [
                ("Snooze 30 Days", "Snoozed until Jan 25, 2027."),
                ("Don't Show This Again", "Hidden. It won't show here again."),
            ] {
                let bench = await AttentionBench()
                let item = try bench.only("uncategorized_other")
                #expect(item.buttonTitles == ["Show Them"] && item.title == "9 transactions")
                try await bench.press(title, on: item)
                #expect(try bench.now(item).status == status)
                #expect(try bench.now(item).canUndo)
                try await bench.model.perform(.undo, on: item.id)
                #expect(bench.last?.body == ["kind": "uncategorized_other", "decision": "restore"])
                await eventually("it is back") { bench.model.item(item.id)?.status == nil }
            }
        }

        @Test func whatWasDoneForYouIsSentToReview() async throws {
            let bench = await AttentionBench()
            let item = try bench.only("confirmed_automatically")
            #expect(item.defaultButton == nil, "nothing waits, so Return does nothing")
            #expect(item.buttonTitles == ["Send to Review"] && item.comparison != nil)
            try await bench.press("Send to Review", on: item)
            #expect(bench.last?.call == "POST /matching/\(item.server)/review")
            #expect(try bench.now(item).status == "Sent back for your review.")
        }

        @Test func aRowAttachedToASplitIsDetached() async throws {
            let bench = await AttentionBench(waits: false) { backend in
                backend.answer("/suggestions/attached-automatically") { _ in
                    try .synthetic([
                        [
                            "suggestion_id": "attached", "label": "Payroll split",
                            "account_id": "a", "account_name": "Savings",
                            "posted_date": "2026-12-20", "posted_amount": "50.0000", "rows": 1,
                            "split_date": "2026-12-19", "split_transaction_id": "t",
                            "line_target": "[assets.savings]", "decided_at": "2026-12-25T10:00:00Z",
                        ]
                    ])
                }
            }
            await eventually("both kinds") {
                bench.model.groups.last { $0.id == "confirmed_automatically" }?.items.count == 2
            }
            let item = try bench.item("Payroll split")
            #expect(item.buttonTitles == ["Undo"])
            // Its own undo is the server's of the suggestion.
            try? await bench.press("Undo", on: item)
            #expect(bench.last?.call == "POST /suggestions/attached/undo")
        }

        @Test func aSignChangeIsAcknowledged() async throws {
            let bench = await AttentionBench()
            let item = try bench.only("sign_changes")
            #expect(item.buttonTitles.first == "Acknowledge" && item.tables.count == 1)
            try await bench.press("Acknowledge", on: item)
            #expect(try bench.now(item).status?.hasPrefix("Acknowledged.") == true)
        }

        @Test func problemsLeadToWhereTheyAreFixed() async throws {
            let bench = await AttentionBench()
            let bank = try bench.only("bank_connections")
            #expect(bank.title == "Example Credit Union")
            #expect(bank.facts == "Sign in again at the bank.")
            #expect(bank.texts == ["Sign in again at SimpleFIN Bridge."])
            #expect(bank.defaultButton?.action == .go(.connections))
            let rule = try bench.only("rules_to_closed_accounts")
            #expect(rule.facts == "Sends rows to Old Savings, which is closed")
            #expect(rule.defaultButton?.action == .go(.rules))
            for type in ["uncategorized", "reconciliation_adjustments"] {
                let item = try bench.only(type)
                #expect(item.defaultButton?.title == "Open in Register", "\(type)")
            }
        }

        @Test func aStalePriceIsRecorded() async throws {
            let bench = await AttentionBench()
            let item = try bench.only("stale_prices")
            #expect(item.prices.map(\.symbol) == ["EXBND"])
            #expect(item.prices.first?.facts.contains("at the price of") == true)
            let day = try #require(bench.model.lastPriceDay)
            try await bench.model.recordPrice(
                #require(Money("101.25")), of: "EXBND", on: day, item: item.id)
            #expect(bench.last?.call == "POST /prices")
            #expect(
                bench.last?.body == [
                    "symbol": "EXBND", "date": .string(day.iso), "close": "101.25",
                ])
            #expect(try bench.now(item).prices.first?.status == "Recorded price for EXBND.")
        }

        // MARK: When it does not go through

        @Test func aCardDecidedSomewhereElseSaysSoAndTheListReadsAgain() async throws {
            let bench = await AttentionBench(.elsewhere)
            let card = try bench.item("Spotify")
            try await bench.press("Create Scheduled Transaction", on: card)
            let done = try bench.now(card)
            #expect(done.status == "This was already decided; nothing was changed.")
            #expect(!done.canUndo && done.problem == nil)
            await eventually("the list reads again") {
                !bench.model.allCards.contains { $0.id == card.server }
            }
        }

        @Test func aFailedWriteSaysWhyOnItsItemAndCanBeTriedAgain() async throws {
            let bench = await AttentionBench()
            let card = try bench.item("Spotify")
            bench.backend.answer("/suggestions/{id}/decide") { _ in
                throw SyntheticRefusal(status: 503, sentence: "The server is restarting.")
            }
            await #expect(throws: PurserError.self) {
                try await bench.press("Create Scheduled Transaction", on: card)
            }
            var now = try bench.now(card)
            #expect(now.problem == "The server is restarting." && now.status == nil && !now.isBusy)
            #expect(now.buttonTitles == card.buttonTitles)
            bench.backend.answer("/suggestions/{id}/decide", with: bench.server.decide)
            try await bench.press("Create Scheduled Transaction", on: card)
            now = try bench.now(card)
            #expect(now.problem == nil && now.status == "Scheduled transaction created.")
        }

        /// Return and nothing else, from the first item to the last.
        @Test func theListIsClearedByItsDefaultButtons() async throws {
            let bench = await AttentionBench()
            var opened: [String] = []
            for _ in 0..<80 {
                guard var open = bench.model.open, open.status == nil || open.followUp != nil
                else { break }
                // Which bank row is whose has no answer until the person gives one.
                if open.pairing != nil, open.defaultButton == nil {
                    try await bench.model.perform(.choose(entry: 0, bank: 0), on: open.id)
                    open = try bench.now(open)
                }
                guard let button = open.defaultButton else { break }
                if opened.last != open.id { opened.append(open.id) }
                switch button.action {
                case .find: try await bench.model.link(open.id, to: "any")
                case .settle:
                    try await bench.model.settle(
                        open.id, amount: #require(Money("1")), on: #require(LedgerDay("2026-12-26"))
                    )
                case .link: try await bench.model.link(open.id, options: LinkOptions())
                case let action where action.needsPage: bench.model.advance(from: open.id)
                default: try await bench.model.perform(button.action, on: open.id)
                }
            }
            #expect(opened.count == Set(opened).count, "none comes twice")
            #expect(
                opened.count == bench.model.items.count - 2, "all but the price and what is done")
            await eventually("the matches are all decided") { bench.model.smallMatches.isEmpty }
        }
    }
}
