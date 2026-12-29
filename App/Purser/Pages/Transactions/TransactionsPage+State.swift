import Foundation
import PurserKit

/// What the window remembers of the page: ids and layout.
extension TransactionsPage {
    /// The filters write no search, payee or date. Whether the link's own are still on is enough
    /// to bring them back while the window remembers the link.
    private struct State: Codable {
        var filters: TransactionFilters
        var keepsPayee = false
        var keepsDates = false
        var table: Data
    }

    func saveState() -> Data? {
        guard let filters = model?.filters else { return nil }
        return try? JSONEncoder().encode(
            State(
                filters: filters, keepsPayee: filters.payee == linked.payee,
                keepsDates: filters.rows.dates == linked.rows.dates, table: table.saveState()))
    }

    func restoreState(_ data: Data) {
        guard let model, let state = try? JSONDecoder().decode(State.self, from: data) else {
            return
        }
        var filters = state.filters
        if state.keepsPayee { filters.payee = linked.payee }
        if state.keepsDates { filters.rows.dates = linked.rows.dates }
        filters.rows.search = model.filters.rows.search
        model.filters = filters
        table.restoreState(state.table)
        takeOrder()
    }
}
