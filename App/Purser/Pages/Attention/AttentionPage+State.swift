import Foundation
import PurserKit

/// What the window remembers of the page: ids and places, never an item's words.
extension AttentionPage {
    private struct Saved: Codable {
        var level: String?
        var sort: String?
        var type: String?
        var account: String?
        var open: AttentionModel.OpenItem?
        var place: AttentionList.Place?
    }

    func saveState() -> Data? {
        guard let model else { return nil }
        return try? JSONEncoder().encode(
            Saved(
                level: model.level.rawValue, sort: model.sort.rawValue, type: model.type,
                account: model.account, open: model.openItem, place: list.place))
    }

    func restoreState(_ data: Data) {
        guard let model, let saved = try? JSONDecoder().decode(Saved.self, from: data)
        else { return }
        if let sort = saved.sort.flatMap(AttentionSort.init) { model.sort(sort) }
        model.filter(account: saved.account)
        // A link says itself what opens.
        if case .attentionItem = route { return }
        if let level = saved.level.flatMap(AttentionLevel.init) { model.show(level) }
        model.filter(type: saved.type)
        if let open = saved.open { model.restore(open: open) }
        if let place = saved.place { list.restore(place) }
    }
}
