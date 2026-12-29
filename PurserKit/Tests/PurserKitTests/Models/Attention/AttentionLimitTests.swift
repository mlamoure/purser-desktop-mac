import Foundation
import Synchronization
import Testing

@testable import PurserKit

extension AttentionSuites {
    /// The first few items, as the Overview shows them.
    @MainActor @Suite struct AttentionLimitTests {
        private final class Asked: Sendable {
            let paths = Mutex<Set<String>>([])
        }

        @Test func theFirstItemsOfTheMostUrgentTypes() async throws {
            let all = await AttentionBench()
            let bench = await AttentionBench(limit: 3)
            #expect(bench.model.items.map(\.id) == all.model.items.prefix(3).map(\.id))
            #expect(bench.model.leavesOut)
            #expect(bench.model.openID == bench.model.items.first?.id)
            for section in bench.model.groups {
                #expect(!section.canDismissAll && section.bulkCount == 0 && section.more == 0)
                #expect(!section.items.isEmpty)
            }
        }

        @Test func aLimitOverEverythingLeavesOutNothingButWhatWasDone() async throws {
            let all = await AttentionBench()
            let bench = await AttentionBench(limit: 500)
            let waiting = all.model.groups.filter { $0.level != .done }.flatMap(\.items)
            #expect(bench.model.items.map(\.id) == waiting.map(\.id))
            #expect(!bench.model.leavesOut)
        }

        @Test func whatIsNotShownIsNotRead() async throws {
            let asked = Asked()
            let bench = await AttentionBench(limit: 3) { backend in
                for path in ["/rules", "/holdings/portfolio", "/matching/auto-confirmed"] {
                    guard let answer = backend.handler(of: path) else { continue }
                    backend.answer(path) { request in
                        asked.paths.withLock { _ = $0.insert(path) }
                        return try answer(request)
                    }
                }
            }
            #expect(bench.model.items.count == 3)
            #expect(asked.paths.withLock { $0 }.isEmpty)
        }

        /// What was decided stays with its Undo, and the next one that waits comes in under it.
        @Test func aDecidedItemStaysAndTheNextComesIn() async throws {
            let all = await AttentionBench()
            let bench = await AttentionBench(limit: 3)
            let first = try #require(
                bench.model.items.first {
                    $0.actions.contains { $0.action == .remind }
                        || $0.actions.contains { $0.action == .accept }
                })
            let action: AttentionAction =
                first.actions.contains { $0.action == .accept } ? .accept : .remind
            try await bench.model.perform(action, on: first.id)
            await bench.settled()
            #expect(try bench.now(first).status != nil)
            #expect(bench.model.items.count { $0.status == nil } == 3)
            let next = all.model.items[3].id
            #expect(bench.model.items.contains { $0.id == next })
        }

        @Test func nothingWaitsNothingShows() async throws {
            let bench = await AttentionBench(.empty, limit: 3)
            #expect(bench.model.groups.isEmpty && !bench.model.leavesOut)
        }
    }
}
