import Foundation

/// A table's top-level rows: all of them, or the pages of a longer list that were read so far.
///
/// The list is as long as the read's total from the first page on; a place whose page has not
/// arrived is empty. When a page brings another total, or a row that was elsewhere, the places of
/// the other rows may be wrong: they stay on screen and are asked for again.
struct TableRows<Row: Identifiable> {
    /// What a page changed.
    enum Change: Equatable {
        /// The rows in these places; every other row is where it was.
        case values(Range<Int>)
        /// The list's length, or where rows are.
        case structure
    }

    private struct Place {
        var row: Row?
        /// Shown, but read before the list moved.
        var isStale = false
    }

    private var places: [Place] = []
    private var indexes: [Row.ID: Int] = [:]

    /// A new row that is being typed, on the first line, before every row of the list. It is no
    /// part of the list: what is read, counted and selected leaves it out.
    var draft: Row?
    /// How far the list's rows stand below their own places.
    private var shift: Int { draft == nil ? 0 : 1 }

    /// The lines there are, the draft's among them.
    var count: Int { places.count + shift }
    /// How long the list is.
    var listed: Int { places.count }
    /// Every row is here and where the server has it.
    private(set) var isComplete = true

    /// By line, as every place here but those of a page.
    subscript(index: Int) -> Row? { index < shift ? draft : places[index - shift].row }

    /// Without a copy of the row, for going through all of them.
    func id(at index: Int) -> Row.ID? {
        index < shift ? draft?.id : places[index - shift].row?.id
    }

    func index(of id: Row.ID) -> Int? {
        if let draft, draft.id == id { return 0 }
        return indexes[id].map { $0 + shift }
    }

    var loaded: [Row] { places.compactMap(\.row) }
    /// How many rows are here.
    var loadedCount: Int { indexes.count }

    /// Whether these are the rows that are here, in this order.
    func isList(_ rows: [Row]) -> Bool {
        isComplete && rows.count == places.count
            && zip(places, rows).allSatisfy { $0.row?.id == $1.id }
    }

    /// The lines of all rows of the list.
    var lines: Range<Int> { shift..<count }

    mutating func replaceAll(_ rows: [Row]) {
        places = rows.map { Place(row: $0) }
        index()
        isComplete = true
    }

    /// Another order of the same rows: the length stays, and every row is asked for again.
    mutating func forget() {
        places = Array(repeating: Place(), count: places.count)
        indexes = [:]
        isComplete = places.isEmpty
    }

    mutating func setPage(_ rows: [Row], at offset: Int, total: Int) -> Change {
        // An answer that is longer than its total was read while the list grew.
        let total = max(total, rows.isEmpty ? 0 : offset + rows.count)
        let offset = min(offset, total)
        let page = offset..<(offset + rows.count)
        var moved = total != places.count
        if total < places.count {
            for place in places[total...] { if let row = place.row { indexes[row.id] = nil } }
            places.removeSubrange(total...)
        } else if moved {
            places += Array(repeating: Place(), count: total - places.count)
        }
        for row in rows {
            if let index = indexes[row.id], !page.contains(index) {
                // The row came from there, so the rows between moved too.
                places[index] = Place()
                indexes[row.id] = nil
                moved = true
            }
        }
        // Which rows of a page changed places, the page alone cannot say.
        for (index, row) in zip(page, rows) {
            guard let old = places[index].row else { continue }
            if old.id != row.id { moved = true }
            indexes[old.id] = nil
        }
        // Only this page's rows are other ones: of a long list, going through every row for a
        // change to one would hold up a scroll.
        for (index, row) in zip(page, rows) {
            // The first of two in one answer counts, once the list has to be read again anyway.
            let isTwice = moved && indexes[row.id] != nil
            places[index] = isTwice ? Place() : Place(row: row)
            if !isTwice { indexes[row.id] = index }
        }
        if moved {
            for index in places.indices where !page.contains(index) && places[index].row != nil {
                places[index].isStale = true
            }
        }
        isComplete = places.allSatisfy { $0.row != nil && !$0.isStale }
        return moved ? .structure : .values((page.lowerBound + shift)..<(page.upperBound + shift))
    }

    /// The ranges to read for the lines in `visible`, nearest first: the pages they touch, the next
    /// one, then the one before. Only what is missing, never what is in `asked`, at most `limit`.
    func wanted(
        _ visible: Range<Int>, page: Int, asked: [Range<Int>], limit: Int
    ) -> [Range<Int>] {
        guard !isComplete, limit > 0, !places.isEmpty else { return [] }
        let visible = max(0, visible.lowerBound - shift)..<max(0, visible.upperBound - shift)
        let last = (places.count - 1) / page
        let from = min(visible.lowerBound / page, last)
        let to = min(max(visible.upperBound - 1, visible.lowerBound) / page, last)
        var found: [Range<Int>] = []
        for number in Array(from...max(from, to)) + [to + 1, from - 1] where (0...last) ~= number {
            let whole = number * page..<min((number + 1) * page, places.count)
            guard let first = whole.first(where: isMissing), let end = whole.last(where: isMissing)
            else { continue }
            let range = first..<(end + 1)
            if asked.contains(where: { $0.overlaps(range) }) { continue }
            found.append(range)
            if found.count == limit { break }
        }
        return found
    }

    private func isMissing(_ index: Int) -> Bool {
        places[index].row == nil || places[index].isStale
    }

    private mutating func index() {
        indexes = Dictionary(minimumCapacity: places.count)
        for (index, place) in places.enumerated() {
            // A row that moved down is in two pages until the later one is read again.
            if let id = place.row?.id, indexes.updateValue(index, forKey: id) != nil {
                places[index] = Place()
                indexes[id] = places.firstIndex { $0.row?.id == id }
            }
        }
    }
}
