import Foundation
import Testing

@testable import PurserKit

extension AttentionSuites {
    /// The list narrowed to one type, and what stands beside the numbers.
    @MainActor @Suite struct AttentionTypeTests {
        @Test func theListIsNarrowedToOneType() async throws {
            let bench = await AttentionBench()
            let choices = bench.model.typeChoices
            #expect(choices.map(\.id) == bench.model.groups.map(\.id))
            #expect(choices.map(\.count) == bench.model.groups.map(\.count))
            bench.model.filter(type: "recommended_schedules")
            #expect(bench.model.groups.map(\.id) == ["recommended_schedules"])
            #expect(bench.model.open?.type == "recommended_schedules")
            // The others stay to be chosen, and nothing says that all is clear.
            #expect(bench.model.typeChoices.map(\.id) == choices.map(\.id))
            #expect(bench.model.clearLine == nil)
            bench.model.filter(type: nil)
            #expect(bench.model.groups.map(\.id) == choices.map(\.id))
        }

        @Test func aLevelOffersItsOwnTypesAndEndsTheChoice() async throws {
            let bench = await AttentionBench()
            bench.model.filter(type: "late_bills")
            bench.model.show(.recommendations)
            #expect(bench.model.type == nil)
            let types = bench.model.typeChoices.map(\.id)
            #expect(types.contains("recommended_schedules") && !types.contains("late_bills"))
        }

        @Test func aLinkShowsItsItemWhateverWasChosen() async throws {
            let bench = await AttentionBench()
            bench.model.filter(type: "recommended_schedules")
            bench.model.show(type: "late_bills", item: nil)
            #expect(bench.model.type == nil && bench.model.open?.type == "late_bills")
        }

        @Test func uncategorizedSaysItsTwoNumbers() async throws {
            let bench = await AttentionBench()
            let summary = try #require(bench.model.summary)
            let type = try #require(summary.type("uncategorized"))
            #expect(
                try bench.group("uncategorized").detail
                    == "\(type.counted) in the last \(summary.uncategorizedDays) days · "
                    + "\(type.count) in all")
        }

        @Test func evidenceOpensItsTransactionsAndSaysWhatItsStrengthIs() async throws {
            let bench = await AttentionBench()
            let card = try bench.item("Spotify")
            let help =
                "A heuristic evidence score, not a probability that the suggestion is correct."
            let strength = try #require(card.badges.first { $0.text.hasPrefix("Pattern strength") })
            #expect(strength.help == help)
            try await bench.press("Show Evidence", on: card)
            await eventually("the evidence") {
                bench.model.item(card.id)?.tables.isEmpty == false
            }
            let open = try bench.now(card)
            let table = try #require(open.tables.first)
            #expect(table.places.count == table.rows.count)
            let account = try #require(
                bench.model.accounts.first { card.facts.hasSuffix($0.name) }
            ).id
            for place in table.places {
                guard case .row(account, _)? = place else {
                    Issue.record("not on its account: \(String(describing: place))")
                    continue
                }
            }
            #expect(open.texts.contains("\(strength.text): \(help)"))
            let gap = try #require(open.texts.first { $0.hasPrefix("Typical gap") })
            #expect(gap.contains(" · amount variability "), "\(gap)")
        }
    }
}
