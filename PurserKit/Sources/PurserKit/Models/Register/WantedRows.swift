import Foundation

/// The rows that a person chose in a list before all of them were read. A file of them has every
/// one or is not made.
public enum WantedRows: Equatable, Sendable {
    /// The whole list was selected: every row but these.
    case allExcept(Set<String>)
    /// Rows by their ids, and the places of others that were not read. `known` are the rows that
    /// were, by their places: only while they stand there do the places mean the same rows.
    case some(ids: Set<String>, places: IndexSet, known: [Int: String])

    /// Them, from the whole list as it was read afterwards. Throws when it is another list now.
    public func pick(from all: [RegisterTransaction]) throws -> [RegisterTransaction] {
        switch self {
        case .allExcept(let ids):
            return all.filter { !ids.contains($0.id) }
        case .some(let ids, let places, let known):
            let stand = known.allSatisfy { place, id in
                all.indices.contains(place) && all[place].id == id
            }
            guard places.isEmpty || stand else { throw WholeRegister.Changed() }
            let found = all.enumerated().filter { place, row in
                ids.contains(row.id) || places.contains(place)
            }
            guard found.count == ids.count + places.count else { throw WholeRegister.Changed() }
            return found.map(\.element)
        }
    }
}
