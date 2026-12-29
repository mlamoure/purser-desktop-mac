import Foundation
import PurserKit

/// What the window remembers of the page: the view in front, what they all share, and what each
/// says of itself.
extension InvestmentsPage {
    private struct State: Codable {
        var view: String
        var views: [String: Data]
        var choices: InvestmentChoices.Saved?
    }

    func saveState() -> Data? {
        let states = remembered.merging(made.compactMapValues { $0.saveState() }) { $1 }
        return try? JSONEncoder().encode(
            State(view: shown, views: states, choices: choices.saved))
    }

    func restoreState(_ data: Data) {
        guard let state = try? JSONDecoder().decode(State.self, from: data) else { return }
        state.choices.map(choices.restore)
        remembered = state.views
        for (id, view) in made {
            if let state = remembered.removeValue(forKey: id) { view.restoreState(state) }
        }
        currentView = state.view
    }
}
