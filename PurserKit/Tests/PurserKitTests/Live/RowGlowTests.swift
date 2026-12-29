import Foundation
import Testing

@testable import PurserKit

@MainActor @Suite struct RowGlowTests {
    private struct Row: Identifiable, Equatable {
        let id: String
        var amount = "-1.00"
    }

    private let clock = TestClock()
    private let glow: RowGlow<Row>
    private let rows = [Row(id: "b"), Row(id: "a")]

    init() { glow = RowGlow(clock: clock) }

    private func notice(_ ids: String..., by agent: String? = nil) -> ChangeNotice {
        ChangeNotice(rows: ids.map { ChangedRow(type: "transaction", id: $0) }, agentName: agent)
    }

    private func apply(_ old: [Row], _ new: [Row], _ notice: ChangeNotice? = nil) {
        glow.apply(old: old, new: new, notice: notice) { $0 != $1 }
    }

    @Test func aChangedRowKeepsWhatItWasAndWhoChangedIt() async {
        apply(
            rows, [Row(id: "new"), Row(id: "b"), Row(id: "a", amount: "-1.50")],
            notice("a", "b", by: "Robin"))
        #expect(glow.state(of: "a")?.previous == Row(id: "a"))
        #expect(glow.state(of: "a")?.agentName == "Robin")
        // Named by the notice, though nothing it shows changed.
        #expect(glow.state(of: "b") != nil && glow.state(of: "b")?.previous == nil)
        #expect(glow.state(of: "b")?.agentName == "Robin")
        #expect(glow.state(of: "new") != nil && glow.state(of: "new")?.agentName == nil)
        await clock.pass(.seconds(4))
        await eventually("fades") { glow.state(of: "a") == nil && glow.state(of: "new") == nil }
    }

    @Test func anUnchangedAnswerDoesNotGlow() {
        apply(rows, rows)
        #expect(glow.state(of: "a") == nil)
    }

    @Test func aBulkWriteDoesNotGlow() async {
        glow.expect(ChangeNotice(rows: [], isBulk: true), in: rows)
        let more = [Row(id: "c")] + rows
        apply(rows, more)
        // The table's next read brings the rest of the same write.
        apply(more, [Row(id: "d")] + more)
        #expect(glow.state(of: "c") == nil && glow.state(of: "d") == nil)
        await clock.pass(.seconds(1))
        await clock.pass(.seconds(4))
        // Later changes are others again.
        await eventually("the notice is over") {
            apply(rows, more)
            return glow.state(of: "c") != nil
        }
    }

    @Test func aNoticeWithoutAnAnswerGlowsAfterASecond() async {
        glow.expect(notice("a", "absent"), in: rows)
        #expect(glow.state(of: "a") == nil)
        await clock.pass(.seconds(1))
        await eventually("glows by itself") { glow.state(of: "a") != nil }
        #expect(glow.state(of: "absent") == nil)
    }

    @Test func aLateAnswerStillHasTheAgentsName() async {
        glow.expect(notice("new", by: "Robin"), in: rows)
        await clock.pass(.seconds(1))
        // Another read of the same table answers first, without the row.
        apply(rows, rows)
        apply(rows, [Row(id: "new")] + rows)
        #expect(glow.state(of: "new")?.agentName == "Robin")
    }

    @Test func aNoticeIsTooOldAfterFiveSeconds() async {
        glow.expect(notice("new", by: "Robin"), in: rows)
        await clock.pass(.seconds(1))
        await clock.pass(.seconds(4))
        await eventually("forgets the notice") { !glow.isExpecting }
        apply(rows, [Row(id: "new")] + rows)
        #expect(glow.state(of: "new") != nil && glow.state(of: "new")?.agentName == nil)
    }

    @Test func aSecondChangeGlowsForItsOwnFourSeconds() async {
        let first = [Row(id: "a", amount: "-2.00")]
        apply([Row(id: "a")], first, notice("a", by: "Robin"))
        await eventually("glows") { clock.waits.contains(.seconds(4)) }
        clock.advance(by: .seconds(3))
        // Named again, with nothing new to show: what it was before stays.
        apply(first, first, notice("a"))
        await eventually("glows again") { clock.waits.count { $0 == .seconds(4) } >= 2 }
        clock.advance(by: .seconds(3))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(glow.state(of: "a")?.previous == Row(id: "a"))
        #expect(glow.state(of: "a")?.agentName == "Robin")
        clock.advance(by: .seconds(1))
        await eventually("fades") { glow.state(of: "a") == nil }
    }

    @Test func theTableHearsWhatToDrawAgain() async {
        var heard: [Set<String>] = []
        glow.onChange = { heard.append($0) }
        apply(rows, [Row(id: "new")] + rows)
        await clock.pass(.seconds(4))
        await eventually("hears the end") { heard == [["new"], ["new"]] }
    }

    @Test func aUUIDIsFoundHoweverItIsWritten() throws {
        struct Item: Identifiable {
            let id: UUID
        }
        let glow = RowGlow<Item>(clock: clock)
        let item = Item(id: UUID())
        let notice = notice(item.id.uuidString.lowercased())
        glow.apply(old: [item], new: [item], notice: notice) { _, _ in false }
        #expect(glow.state(of: item.id) != nil)
    }
}
