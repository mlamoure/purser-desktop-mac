import Foundation
import Testing

@testable import PurserKit

/// The rows of a file, picked from a list that was read after they were chosen.
@Suite struct WantedRowsTests {
    private func list(_ count: Int = 6) async throws -> [RegisterTransaction] {
        let client = PurserClient(SyntheticBackend(rows: 60))
        let whole = try await WholeRegister.read(
            client: client, query: [], order: RegisterOrder())
        return Array(whole.rows.prefix(count))
    }

    @Test func everyRowButSome() async throws {
        let all = try await list()
        let left = try WantedRows.allExcept([all[1].id, "gone"]).pick(from: all)
        #expect(left.map(\.id) == [0, 2, 3, 4, 5].map { all[$0].id })
    }

    @Test func rowsByNameAndByPlace() async throws {
        let all = try await list()
        let known = [0: all[0].id, 1: all[1].id]
        let found = try WantedRows.some(
            ids: [all[1].id], places: IndexSet([3, 4]), known: known
        ).pick(from: all)
        #expect(found.map(\.id) == [1, 3, 4].map { all[$0].id })
    }

    /// A row came in above them: the places mean other rows now.
    @Test func aListThatMovedIsRefused() async throws {
        let all = try await list()
        let known = [0: all[0].id, 1: all[1].id]
        let wanted = WantedRows.some(ids: [all[1].id], places: IndexSet([3]), known: known)
        #expect(throws: WholeRegister.Changed.self) {
            try wanted.pick(from: [all[5]] + all.dropLast())
        }
        // One of the rows went.
        #expect(throws: WholeRegister.Changed.self) {
            try WantedRows.some(ids: [all[1].id], places: [], known: [:])
                .pick(from: [all[0], all[2]])
        }
        // By name alone, the order says nothing.
        let ids: Set = [all[1].id, all[4].id]
        #expect(
            try WantedRows.some(ids: ids, places: [], known: known).pick(from: all.reversed())
                .count == 2)
    }
}
