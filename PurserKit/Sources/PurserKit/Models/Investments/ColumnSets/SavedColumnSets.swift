import Foundation
import Observation

/// A set of columns the person named.
public struct SavedColumnSet: Identifiable, Hashable, Sendable {
    public let id: String
    public var name: String
    /// In the order they stand.
    public var columns: [HoldingColumn]

    public init(id: String = UUID().uuidString, name: String, columns: [HoldingColumn]) {
        self.id = id
        self.name = name
        self.columns = columns
    }

    static let fewest = 2
    static let most = 8
    static let longestName = 40
}

/// The person's own column sets, kept on this Mac.
@MainActor @Observable public final class SavedColumnSets {
    public private(set) var all: [SavedColumnSet]

    @ObservationIgnored private let preferences: UserDefaults
    private static let key = "investments.columnSets"
    static let most = 12

    private struct Stored: Codable {
        var id: String?
        var name: String?
        var columns: [String]?
    }

    private static let known = NSMapTable<UserDefaults, SavedColumnSets>.weakToStrongObjects()

    /// One for each store of preferences, whatever windows there are.
    public static func of(_ preferences: UserDefaults) -> SavedColumnSets {
        if let sets = known.object(forKey: preferences) { return sets }
        let sets = SavedColumnSets(preferences: preferences)
        known.setObject(sets, forKey: preferences)
        return sets
    }

    init(preferences: UserDefaults) {
        self.preferences = preferences
        let stored =
            preferences.data(forKey: Self.key).flatMap {
                try? JSONDecoder().decode([Stored].self, from: $0)
            } ?? []
        var sets: [SavedColumnSet] = []
        for set in stored.compactMap(Self.cleaned) where !sets.contains(where: { $0.id == set.id })
        {
            sets.append(set)
        }
        all = Array(sets.prefix(Self.most))
    }

    /// Without the columns this release does not know. Nil for a set that could not have been saved.
    private static func cleaned(_ stored: Stored) -> SavedColumnSet? {
        guard let id = stored.id, HoldingColumnSet(rawValue: id) == nil, let name = stored.name,
            !name.trimmingCharacters(in: .whitespaces).isEmpty,
            name.count <= SavedColumnSet.longestName
        else { return nil }
        var columns: [HoldingColumn] = []
        for column in (stored.columns ?? []).compactMap(HoldingColumn.init)
        where !columns.contains(column) { columns.append(column) }
        guard columns.contains(.value),
            (SavedColumnSet.fewest...SavedColumnSet.most).contains(columns.count)
        else { return nil }
        return SavedColumnSet(id: id, name: name, columns: columns)
    }

    public var isFull: Bool { all.count >= Self.most }

    /// Adds a set, or changes the one with its id.
    func save(_ set: SavedColumnSet) {
        if let index = all.firstIndex(where: { $0.id == set.id }) {
            all[index] = set
        } else if !isFull {
            all.append(set)
        }
        store()
    }

    public func delete(_ id: String) {
        all.removeAll { $0.id == id }
        store()
    }

    private func store() {
        let stored = all.map {
            Stored(id: $0.id, name: $0.name, columns: $0.columns.map(\.rawValue))
        }
        if let data = try? JSONEncoder().encode(stored) {
            preferences.set(data, forKey: Self.key)
        }
    }

    /// The set with these columns in this order. A set is the same however it came to be shown.
    public func shown(_ columns: [HoldingColumn]) -> SavedColumnSet? {
        all.first { $0.columns == columns }
    }
}
