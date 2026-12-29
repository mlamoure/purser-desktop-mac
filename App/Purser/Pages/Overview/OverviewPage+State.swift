import Foundation
import PurserKit

extension OverviewPage {
    /// What the window remembers: ids and places, never a row's words.
    private struct Saved: Codable {
        var coming: Data?
        var recent: Data?
        var scroll: CGFloat
    }

    func saveState() -> Data? {
        let saved = Saved(
            coming: tables.coming.saveState(), recent: tables.recent.saveState(),
            scroll: scroll.saved)
        return try? JSONEncoder().encode(saved)
    }

    func restoreState(_ data: Data) {
        guard let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        saved.coming.map(tables.coming.restoreState)
        saved.recent.map(tables.recent.restoreState)
        scroll.start = saved.scroll
    }
}
