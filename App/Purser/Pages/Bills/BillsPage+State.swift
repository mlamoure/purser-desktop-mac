import Foundation
import PurserKit

/// What the window remembers of the page: ids and layout.
extension BillsPage {
    private struct State: Codable {
        var status: String
        var table: Data
        /// The accounts whose lists are closed, and the schedules whose occurrences show.
        var closed: Set<BillsRow.ID>
        var open: Set<[BillsRow.ID]>
        var selected: Set<BillsRow.ID>
    }

    func saveState() -> Data? {
        let state = State(
            status: model.status.rawValue, table: table.saveState(),
            closed: listed.filter { !table.openPaths.contains([$0]) },
            open: table.openPaths.filter { $0.count > 1 },
            selected: awaited.union(table.selection.map(\.id)))
        return try? JSONEncoder().encode(state)
    }

    func restoreState(_ data: Data) {
        guard let state = try? JSONDecoder().decode(State.self, from: data) else { return }
        // The page was there already: it stands as the person left it.
        landing = nil
        listed.formUnion(state.closed)
        table.openPaths.formUnion(state.open)
        awaited = state.selected
        if let status = ScheduleStatus(rawValue: state.status) { model.show(status) }
        table.restoreState(state.table)
    }
}
