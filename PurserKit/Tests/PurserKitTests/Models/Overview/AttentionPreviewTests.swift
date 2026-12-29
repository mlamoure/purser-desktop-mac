import Foundation
import PurserAPI
import Testing

@testable import PurserKit

@Suite struct AttentionPreviewTests {
    /// The recorded summary with other counts, each kind's given as (count, counted).
    private func preview(_ counts: [String: (Int, Int)]) throws -> AttentionPreview {
        let base = try recorded("attention-summary")
        var levels: [String: (Int, Int)] = [:]
        let types = (base["types"]?.elements ?? []).map { type -> JSONValue in
            let (count, counted) = counts[type["key"]?.stringValue ?? ""] ?? (0, 0)
            let level = type["level"]?.stringValue ?? ""
            let sum = levels[level] ?? (0, 0)
            levels[level] = (sum.0 + count, sum.1 + counted)
            return type.with(["count": number(count), "counted": number(counted)])
        }
        let shown = (base["levels"]?.elements ?? []).map { level -> JSONValue in
            let (count, counted) = levels[level["key"]?.stringValue ?? ""] ?? (0, 0)
            return level.with(["count": number(count), "counted": number(counted)])
        }
        let counted = levels.values.reduce(0) { $0 + $1.1 }
        return AttentionPreview(
            try answer(
                base,
                ["types": .array(types), "levels": .array(shown), "counted": number(counted)]))
    }

    private func number(_ value: Int) -> JSONValue { .number(Decimal(value)) }

    @Test func whatCountsIsSaid() throws {
        let some = try preview([
            "late_bills": (2, 2), "payment_variations": (3, 3), "recommended_schedules": (1, 0),
        ])
        #expect(some.badges.map(\.text) == ["2 problems", "3 to decide"])
        #expect(some.badges.map(\.isProblem) == [true, false])
        #expect(some.seeAll == "See All 5" && some.clearLine == nil && some.done.isEmpty)
        #expect(try preview(["late_bills": (1, 1)]).badges.map(\.text) == ["1 problem"])
    }

    @Test func nothingToDecideSaysSo() throws {
        #expect(try preview([:]).clearLine == "All clear.")
        // A recommendation is no decision, so the line stands beside it.
        let quiet = try preview(["recommended_schedules": (2, 0)])
        #expect(quiet.clearLine == "All clear." && quiet.seeAll == "See All")
        // Older than the days that count.
        let old = try preview(["uncategorized": (4, 0)])
        #expect(old.clearLine == "Nothing new needs a decision.")
    }

    @Test func whatWasDoneIsOneLinePerKind() throws {
        #expect(
            try preview(["confirmed_automatically": (3, 0)]).done == [
                .init(
                    type: "confirmed_automatically",
                    text: "Done for you · 3 confirmed automatically")
            ])
    }
}
