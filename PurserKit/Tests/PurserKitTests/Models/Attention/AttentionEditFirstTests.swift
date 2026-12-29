import Foundation
import Testing

@testable import PurserKit

extension AttentionSuites {
    /// Recommendations that are changed before they are accepted.
    @MainActor @Suite struct AttentionEditFirstTests {
        private let today = LedgerDay("2026-12-26")!

        private func opened(_ title: String, in bench: AttentionBench) async throws -> (
            item: AttentionItem, schedule: SuggestedSchedule
        ) {
            let item = try bench.item(title, in: "recommended_schedules")
            let found = try #require(
                try await bench.model.suggestedSchedule(item.id, today: today))
            #expect(!found.categories.isEmpty)
            return (item, found.schedule)
        }

        @Test func theFormHoldsWhatIsRecommended() async throws {
            let bench = await AttentionBench()
            let form = try await opened("City Utilities", in: bench).schedule.form
            #expect(form.payee == "City Utilities" && form.memo.isEmpty)
            #expect(form.account == "assets.checking" && form.target == "expenses.utilities")
            #expect(form.amount == Money("-118.55"))
            #expect(form.picker.cadence == .monthly && form.picker.day == 8)
            #expect(form.start == LedgerDay("2026-12-07"))
            let pay = try await opened("Acme Corp Payroll", in: bench).schedule.form
            #expect(pay.picker.cadence == .semimonthly)
            #expect(pay.picker.day == 1 && pay.picker.secondDay == 15)
        }

        @Test func onlyWhatChangedIsSent() async throws {
            let bench = await AttentionBench()
            var (item, schedule) = try await opened("City Utilities", in: bench)
            schedule.form.amount = Money("-120.00")
            schedule.form.picker.day = 9
            schedule.form.start = LedgerDay("2027-01-09")!
            try await bench.model.create(schedule, from: item.id)
            #expect(bench.last?.call == "POST /suggestions/\(item.server)/decide")
            #expect(
                bench.last?.body == [
                    "decision": "edit_then_accept", "reject_scope": "exact",
                    "edits": [
                        "amount": "-120.00", "rrule": "FREQ=MONTHLY;BYMONTHDAY=9",
                        "dtstart": "2027-01-09",
                    ],
                ])
            #expect(try bench.now(item).status == "Scheduled transaction created.")
        }

        @Test func aNewPayeeOrMemoRenamesIt() async throws {
            let bench = await AttentionBench()
            var (_, schedule) = try await opened("City Utilities", in: bench)
            schedule.form.payee = "Example Power"
            #expect(schedule.edits == ["payee": "Example Power", "name": "Example Power"])
            schedule.form.memo = "the flat"
            #expect(schedule.edits["name"] == "the flat")
            schedule.form.payee = ""
            schedule.form.memo = ""
            #expect(schedule.edits == ["payee": nil, "name": "City Utilities"])
            #expect(schedule.missing == "Enter a payee (or a memo) to save.")
        }

        @Test func aCategoryBecomesATransferAndBack() async throws {
            let bench = await AttentionBench()
            var (_, schedule) = try await opened("City Utilities", in: bench)
            schedule.form.target = "[assets.savings]"
            #expect(
                schedule.edits == ["category": nil, "counterparty_account": "assets.savings"])
            schedule.form.target = "expenses.services.subscriptions"
            #expect(schedule.edits == ["category": "expenses.services.subscriptions"])
            schedule.form.target = "expenses.utilities"
            #expect(schedule.edits.isEmpty)
        }

        @Test func withoutAChangeItIsAcceptedAsShown() async throws {
            let bench = await AttentionBench()
            let (item, schedule) = try await opened("City Utilities", in: bench)
            try await bench.model.create(schedule, from: item.id)
            #expect(bench.last?.body == ["decision": "accept", "reject_scope": "exact"])
        }

        /// The picker writes neither the end nor the left-out dates.
        @Test func aRuleKeepsItsEnd() throws {
            let draft: JSONValue = [
                "account": "assets.checking", "payee": "Acme Gym", "amount": "-20.0000",
                "rrule": "FREQ=MONTHLY;BYMONTHDAY=5;UNTIL=20271231", "dtstart": "2027-01-05",
            ]
            var schedule = try #require(
                SuggestedSchedule(draft: draft, name: "Acme Gym", accounts: [], today: today))
            #expect(schedule.edits.isEmpty)
            schedule.form.picker.day = 6
            #expect(schedule.edits == ["rrule": "FREQ=MONTHLY;BYMONTHDAY=6;UNTIL=20271231"])
            schedule.form.picker.cadence = .custom
            #expect(schedule.edits.isEmpty)
        }

        @Test func aRefusalStaysOnTheItemAndInTheForm() async throws {
            let bench = await AttentionBench()
            let (item, schedule) = try await opened("City Utilities", in: bench)
            bench.backend.answer("/suggestions/\(item.server)/decide") { _ in
                throw SyntheticRefusal(status: 422, sentence: "invalid schedule draft: rrule")
            }
            await #expect(throws: PurserError.self) {
                try await bench.model.create(schedule, from: item.id)
            }
            #expect(try bench.now(item).status == nil)
            #expect(try bench.now(item).problem?.contains("rrule") == true)
        }

        // MARK: A securities-trade rule

        private func tradeRule(in bench: AttentionBench) throws -> (
            item: AttentionItem, rule: SuggestedTradeRule
        ) {
            let item = try #require(
                try bench.group("category_rules").items.first {
                    $0.title.hasPrefix("Securities trades on")
                })
            return (item, try #require(bench.model.suggestedTradeRule(item.id)))
        }

        @Test func aTradeRuleOpensWithWhatIsRecommended() async throws {
            let bench = await AttentionBench()
            let (item, rule) = try tradeRule(in: bench)
            #expect(
                item.buttonTitles == ["Create Draft Rule", "Edit & Accept…", "Show Evidence"])
            #expect(rule.field == .either && rule.mode == .prefix)
            #expect(rule.text == "You Bought" && rule.direction == .debit)
            #expect(item.facts == "payee or bank text starts with “You Bought”")
            let match = try #require(bench.model.items.first { $0.type != item.type })
            #expect(bench.model.suggestedTradeRule(match.id) == nil)
        }

        @Test func onlyWhatChangedOfATradeRuleIsSent() async throws {
            let bench = await AttentionBench()
            var (item, rule) = try tradeRule(in: bench)
            rule.mode = .contains
            rule.text = "  You Sold "
            rule.direction = .either
            try await bench.model.create(rule, from: item.id)
            #expect(bench.last?.call == "POST /suggestions/\(item.server)/decide")
            #expect(
                bench.last?.body == [
                    "decision": "edit_then_accept", "reject_scope": "exact",
                    "edits": [
                        "match_mode": "contains", "match_text": "You Sold", "direction": nil,
                    ],
                ])
            // The draft is there; activating it is the next question.
            #expect(
                try bench.now(item).followUp?.buttons.map(\.title)
                    == ["Activate", "Leave as Draft"])
        }

        @Test func aTradeRuleNeedsATextAndMayBeLeftAsItIs() async throws {
            let bench = await AttentionBench()
            var (item, rule) = try tradeRule(in: bench)
            rule.text = "  "
            #expect(!rule.isReady)
            rule.text = "You Bought "
            #expect(rule.isReady && rule.edits.isEmpty)
            try await bench.model.create(rule, from: item.id)
            #expect(bench.last?.body == ["decision": "accept", "reject_scope": "exact"])
        }
    }
}
