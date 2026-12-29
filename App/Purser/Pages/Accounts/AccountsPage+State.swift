import Foundation
import PurserKit

/// What the window remembers of the page: ids and layout.
extension AccountsPage {
    private struct State: Codable {
        var hidden = false
        var closed = false
        var selected: String?
        var table: Data
    }

    func saveState() -> Data? {
        let state = State(
            hidden: filters.showsHidden, closed: filters.showsClosed,
            selected: selected?.id ?? awaited, table: table.saveState())
        return try? JSONEncoder().encode(state)
    }

    func restoreState(_ data: Data) {
        guard let state = try? JSONDecoder().decode(State.self, from: data) else { return }
        filters.set(hidden: state.hidden, closed: state.closed)
        table.restoreState(state.table)
        // This Mac remembers the folds, for every window.
        table.awaited.open = []
        awaited = state.selected
    }
}
