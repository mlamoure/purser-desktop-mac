import Foundation
import Observation

/// A column set while it is made or changed: its name, its columns and their order.
@MainActor @Observable public final class ColumnSetEditor {
    /// A column that can be in the set.
    public struct Line: Identifiable, Hashable, Sendable {
        public let column: HoldingColumn
        public let isOn: Bool
        public var id: HoldingColumn { column }
        public var title: String { column.title }
        /// Value is in every set.
        public var isFixed: Bool { column == .value }
        public var note: String? {
            isFixed ? "always shown" : column.needsPeriod ? "for the period" : nil
        }
    }

    private let sets: SavedColumnSets
    /// The set that is changed. Nil for a new one.
    private let edited: SavedColumnSet?
    public var name: String {
        didSet {
            if name.count > SavedColumnSet.longestName {
                name = String(name.prefix(SavedColumnSet.longestName))
            }
            if name != oldValue { moved = nil }
        }
    }
    public private(set) var chosen: [HoldingColumn]
    /// Where the last move put a column.
    public private(set) var moved: String?

    /// A new set starts with the columns that are shown.
    public init(
        _ sets: SavedColumnSets, editing set: SavedColumnSet? = nil, from columns: [HoldingColumn]
    ) {
        self.sets = sets
        edited = set
        name = set?.name ?? ""
        chosen = set?.columns ?? columns
        if !chosen.contains(.value) { chosen.append(.value) }
    }

    public var isNew: Bool { edited == nil }
    public var title: String { isNew ? "New Column Set" : "Edit Column Set" }

    /// The chosen columns in their order, then the others.
    public var lines: [Line] {
        chosen.map { Line(column: $0, isOn: true) }
            + HoldingColumn.allCases.filter { !chosen.contains($0) }.map {
                Line(column: $0, isOn: false)
            }
    }

    public func set(_ column: HoldingColumn, on: Bool) {
        guard column != .value, on != chosen.contains(column) else { return }
        moved = nil
        if on { chosen.append(column) } else { chosen.removeAll { $0 == column } }
    }

    public func canMove(_ column: HoldingColumn, by step: Int) -> Bool {
        chosen.firstIndex(of: column).map { chosen.indices.contains($0 + step) } ?? false
    }

    public func move(_ column: HoldingColumn, by step: Int) {
        guard canMove(column, by: step), let index = chosen.firstIndex(of: column) else { return }
        place(column, at: index + step)
    }

    /// Puts a column before the one that is now at `index`, as a drop does.
    public func drop(_ column: HoldingColumn, before index: Int) {
        guard let old = chosen.firstIndex(of: column) else { return }
        // Not among those that are not in the set.
        let index = min(index, chosen.count)
        let new = index > old ? index - 1 : index
        if new != old { place(column, at: new) }
    }

    private func place(_ column: HoldingColumn, at index: Int) {
        chosen.removeAll { $0 == column }
        chosen.insert(column, at: index)
        moved = "\(column.title) moved to \(index + 1) of \(chosen.count)"
    }

    private var isNamed: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty }
    private var isSized: Bool {
        (SavedColumnSet.fewest...SavedColumnSet.most).contains(chosen.count)
    }
    private var isFull: Bool { isNew && sets.isFull }
    public var canSave: Bool { isNamed && isSized && !isFull }

    /// What is missing, or how many columns there are.
    public var status: String {
        if let moved { return moved }
        if isFull {
            return "This Mac keeps \(SavedColumnSets.most) column sets; delete one to add another."
        }
        if !isNamed { return "Name the set to save it." }
        if !isSized {
            return "Choose \(SavedColumnSet.fewest) to \(SavedColumnSet.most) columns; "
                + "\(chosen.count) chosen."
        }
        return "\(chosen.count) columns."
    }

    /// The set as it is kept. Nil while it cannot be.
    public func save() -> SavedColumnSet? {
        guard canSave else { return nil }
        let set = SavedColumnSet(
            id: edited?.id ?? UUID().uuidString,
            name: name.trimmingCharacters(in: .whitespaces), columns: chosen)
        sets.save(set)
        return set
    }

    public func delete() { if let edited { sets.delete(edited.id) } }
}
