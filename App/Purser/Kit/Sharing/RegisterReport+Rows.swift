import PurserKit

extension RegisterReport {
    /// The rows a person takes out of a register. Where they reach past what is read, the whole
    /// list is read and they are picked from it.
    @MainActor func table(
        of taken: TakenRows<RegisterItem>, _ client: PurserClient, query: [(String, String)],
        order: RegisterOrder, progress: @escaping ReportOffer.Progress
    ) async throws -> ReportTable {
        let wanted: WantedRows
        switch taken {
        case .read(let items):
            // A split's line stands for its transaction. The page has made these ready to show.
            var ready = self
            ready.shown = { $0 }
            return try await ready.table(Self.transactions(items), totals: nil, selected: nil)
        case .allExcept(let ids): wanted = .allExcept(ids)
        case .some(let items, let places, let known):
            wanted = .some(
                ids: Set(items.map(\.row.id)), places: places, known: known)
        }
        let whole = try await WholeRegister.read(client: client, query: query, order: order) {
            await progress(ReportProgress(done: $0, total: $1))
        }
        return try await table(wanted.pick(from: whole.rows), totals: nil, selected: nil)
    }

    @MainActor private static func transactions(_ items: [RegisterItem]) -> [RegisterTransaction] {
        var seen = Set<String>()
        return items.map(\.row).filter { seen.insert($0.id).inserted }
    }
}
