import Foundation
import PurserKit

/// What the window remembers of the page: which rows are listed and how the table stands. The search
/// and the dates are left out: they say what a person looked for.
extension AccountPage {
    private struct State: Codable {
        var view: String
        var status: String?
        var needsReview = false
        var showsVoided = false
        var hidesChart = false
        var chart: AccountPageModel.SavedChart?
        var table: Data
        /// Of a brokerage account: the view in front of the register, what each remembers, and what
        /// they share.
        var own: String?
        var owns: [String: Data]?
        var investments: InvestmentChoices.Saved?
    }

    func saveState() -> Data? {
        guard let model else { return nil }
        let filters = model.filters
        return try? JSONEncoder().encode(
            State(
                view: filters.view.rawValue, status: filters.status?.rawValue,
                needsReview: filters.needsReview, showsVoided: filters.showsVoided,
                hidesChart: !layout.showsChart, chart: model.savedChart, table: table.saveState(),
                own: ownView ?? rememberedView,
                owns: ownViews.isEmpty
                    ? rememberedStates
                    : Dictionary(
                        uniqueKeysWithValues: ownViews.compactMap { view, content in
                            content.saveState().map { (view.id, $0) }
                        }),
                investments: investmentChoices.saved))
    }

    func restoreState(_ data: Data) {
        guard let model, let state = try? JSONDecoder().decode(State.self, from: data) else {
            return
        }
        model.filters = RegisterFilters(
            view: RegisterView(rawValue: state.view) ?? .all,
            status: state.status.flatMap(RegisterFilters.Status.init),
            needsReview: state.needsReview, showsVoided: state.showsVoided)
        layout.showsChart = !state.hidesChart
        state.chart.map(model.restore)
        table.restoreState(state.table)
        takeOrder()
        opensOnRegister = state.own == nil
        rememberedView = state.own
        rememberedStates = state.owns ?? [:]
        state.investments.map(investmentChoices.restore)
    }
}
