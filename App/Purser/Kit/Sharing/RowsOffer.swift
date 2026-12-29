import AppKit
import PurserKit

/// Rows that leave Purser as a CSV file, dragged or shared. It is the file that Export… writes of
/// the same rows. Nothing is made of them until the file is asked for.
@MainActor struct RowsOffer {
    typealias Read =
        @MainActor @Sendable (@escaping ReportOffer.Progress) async throws -> ReportTable

    /// The file's, without its extension.
    let name: String
    let showsMemos: Bool
    /// What is counted while they are read: "transactions".
    let counted: String
    /// All of them, or an error: never a part.
    let read: Read

    init(
        _ name: String, showsMemos: Bool = false, counted: String = "rows", read: @escaping Read
    ) {
        self.name = name
        self.showsMemos = showsMemos
        self.counted = counted
        self.read = read
    }

    var fileName: String { ReportFile.name(name) + ".csv" }

    /// Reads what is not read yet and writes the file, away from the main thread.
    func write(to file: URL, progress: @escaping ReportOffer.Progress = { _ in }) async throws {
        let table = try await read(progress)
        do {
            try await ReportFile.write(table, showsMemos: showsMemos, to: file)
        } catch {
            // A full disk leaves the beginning of a file.
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }
}

/// The rows that a person takes out of a table.
enum TakenRows<Row: Identifiable & Sendable> {
    /// Each of them, in the table's order.
    case read([Row])
    /// The whole list, part of which is not read: every row but these.
    case allExcept(Set<Row.ID>)
    /// These, and the rows at places that are not read. `known` are the rows of the list that are,
    /// by their places.
    case some([Row], places: IndexSet, known: [Int: Row.ID])
}

extension TableController {
    /// What is selected, for a file.
    var taken: TakenRows<Row>? {
        if let everyRowExcept { return .allExcept(everyRowExcept) }
        let (rows, unread) = (selection, unreadPlaces)
        if unread.isEmpty, aside.isEmpty { return rows.isEmpty ? nil : .read(rows) }
        let draft = self.rows.lines.lowerBound
        var known: [Int: Row.ID] = [:]
        for place in self.rows.lines {
            if let row = self.rows[place] { known[place - draft] = row.id }
        }
        return .some(
            rows, places: IndexSet(unread.map { $0 - draft }), known: known)
    }

    /// The places of selected lines whose rows are still to be read.
    var unreadPlaces: IndexSet {
        guard !rows.isComplete else { return [] }
        let lines = table.selectedRowIndexes
        guard outline != nil else { return lines.filteredIndexSet { rows[$0] == nil } }
        return IndexSet(
            lines.compactMap { line in
                (node(atRow: line) as? Node).flatMap { $0.row == nil ? $0.index : nil }
            })
    }

    /// The file of these rows. A page that reads its list bit by bit reads the rest itself; a table
    /// that has every row writes them as they show.
    func offer(_ taken: TakenRows<Row>) -> RowsOffer? {
        if let offerRows { return offerRows(taken) }
        guard case .read(let rows) = taken else { return nil }
        return RowsOffer(exportName) { [weak self] _ in
            guard let self else { throw CancellationError() }
            return reportTable(rows: rows)
        }
    }

    /// For a page that has every row: `lines` makes the report's lines of some of them, as Export…
    /// has them.
    func offerRows(
        counted: String = "rows", _ lines: @escaping @MainActor @Sendable ([Row]) -> ReportTable?
    ) {
        offerRows = { [weak self] taken in
            guard let self, case .read(let rows) = taken else { return nil }
            return RowsOffer(exportName, counted: counted) { _ in
                guard let table = lines(rows) else { throw CancellationError() }
                return table
            }
        }
    }

    // MARK: Share

    var canShare: Bool {
        guard offerRows != nil, session == nil else { return false }
        return isGroup == nil ? !table.selectedRowIndexes.isEmpty : !selection.isEmpty
    }

    /// The selection, to be shared.
    var shareRequest: ShareRequest? {
        guard canShare, let taken, let offer = offer(taken) else { return nil }
        let shown = table.rows(in: table.seenRect)
        let line = table.selectedRowIndexes.first { NSLocationInRange($0, shown) }
        return ShareRequest(offer, from: table, row: line)
    }

    /// Share… for the menu of a row. A main window answers it.
    func shareItem(_ taken: TakenRows<Row>, row: Int) -> NSMenuItem? {
        guard offerRows != nil, session == nil, let offer = offer(taken) else { return nil }
        let item = NSMenuItem(
            title: "Share…", action: #selector(RowSharing.shareRows), keyEquivalent: "")
        item.representedObject = ShareRequest(offer, from: table, row: row)
        return item
    }
}

/// Rows to share, and where they are on screen: the system's choices open beside them.
@MainActor final class ShareRequest: NSObject {
    let offer: RowsOffer
    private(set) weak var table: NSTableView?
    private let row: Int?

    init(_ offer: RowsOffer, from table: NSTableView, row: Int?) {
        self.offer = offer
        self.table = table
        self.row = row
    }

    /// The row's part that shows, or the top of the table.
    var place: NSRect {
        guard let table else { return .zero }
        let shown = table.seenRect
        if let row, row >= 0, row < table.numberOfRows {
            let part = table.rect(ofRow: row).intersection(shown)
            if !part.isEmpty { return part }
        }
        return NSRect(x: shown.midX, y: shown.minY, width: 1, height: 1)
    }
}

@MainActor @objc protocol RowSharing {
    /// The item's `representedObject` is a `ShareRequest`.
    func shareRows(_ item: NSMenuItem)
}
