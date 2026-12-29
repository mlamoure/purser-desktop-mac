import Foundation
import PurserKit

/// What the window remembers of the page: ids and layout.
extension BudgetsPage {
    private struct State: Codable {
        var link: BudgetLink
        var isYear: Bool
        var showsArchived: Bool
        var hidesChart: Bool
        var table: Data
        var closed: Set<[BudgetRow.ID]>
        var selected: BudgetRow.ID?
    }

    func saveState() -> Data? {
        guard let view = model.view else { return nil }
        // The current month stays the current one when the page is opened next month.
        let period = view.isCurrent ? nil : BudgetLink.Period(view.period)
        return try? JSONEncoder().encode(
            State(
                link: BudgetLink(budget: model.budget?.id, period: period),
                isYear: view.mode == .year, showsArchived: model.showsArchived,
                hidesChart: !layout.showsChart, table: table.saveState(),
                closed: listed.subtracting(table.openPaths), selected: current?.id))
    }

    func restoreState(_ data: Data) {
        guard let state = try? JSONDecoder().decode(State.self, from: data) else { return }
        listed.formUnion(state.closed)
        layout.showsChart = !state.hidesChart
        selected = state.selected
        model.showArchived(state.showsArchived)
        state.link.budget.map(model.choose)
        model.show(state.isYear ? .year : .month)
        model.show(month: state.link.period?.month)
        table.restoreState(state.table)
    }
}
