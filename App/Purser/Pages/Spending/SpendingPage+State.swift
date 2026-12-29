import Foundation
import PurserKit

/// What the window remembers of the page: ids and layout.
extension SpendingPage {
    /// Of the payees nothing is written but their columns: their ids are names.
    private struct State: Codable {
        var query: SpendingQuery
        var categories: Data
        var open: Set<[SpendingRow.ID]>
        var selected: Set<SpendingRow.ID>
    }

    func saveState() -> Data? {
        // What is still to be selected stays so: a window can close before its rows are read.
        let coming = awaited?.query == model.query ? awaited?.ids ?? [] : []
        return try? JSONEncoder().encode(
            State(
                query: model.query, categories: categories.saveState(),
                open: categories.openPaths,
                selected: coming.union(categories.selection.map(\.id))))
    }

    func restoreState(_ data: Data) {
        guard let state = try? JSONDecoder().decode(State.self, from: data) else { return }
        // The page was there already: it stands as the person left it.
        landing = nil
        categories.openPaths.formUnion(state.open)
        awaited = (state.selected, state.query)
        model.query = state.query
        for path in state.open.compactMap(\.last) { model.open(path) }
        categories.restoreState(state.categories)
    }
}
