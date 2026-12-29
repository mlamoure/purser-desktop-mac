import Foundation
import PurserKit

/// What the window remembers of the page: ids and layout, never a figure.
extension HoldingPage {
    private struct State: Codable {
        var mode: String
        var showsClosedLots: Bool
        var lots: Data
        var closed: Data?
        /// The awards whose schedule shows.
        var schedules: Set<String>?
        var choices: InvestmentChoices.Saved?
        var scroll: CGFloat?
    }

    func saveState() -> Data? {
        try? JSONEncoder().encode(
            State(
                mode: model.mode.rawValue, showsClosedLots: model.showsClosedLots,
                lots: lists.lots.saveState(), closed: lists.closed.saveState(),
                schedules: lists.openSchedules, choices: model.choices.saved,
                scroll: scroll.saved))
    }

    func restoreState(_ data: Data) {
        guard let state = try? JSONDecoder().decode(State.self, from: data) else { return }
        state.choices.map(model.choices.restore)
        model.mode = HoldingChartMode(rawValue: state.mode) ?? model.mode
        model.showsClosedLots = state.showsClosedLots
        lists.lots.restoreState(state.lots)
        state.closed.map(lists.closed.restoreState)
        lists.openSchedules = state.schedules ?? []
        scroll.start = state.scroll
    }
}
