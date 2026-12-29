import AppKit
import PurserKit
import SwiftUI

/// The tables of a holding's page. They belong to the page and not to its views, so that a
/// selection outlives a redraw and the page's commands can ask for it.
@MainActor final class HoldingLists {
    typealias Lots = TableController<FiguresRow<LotColumn>>
    typealias ClosedLots = TableController<FiguresRow<ClosedLotColumn>>
    typealias Vests = TableController<FiguresRow<VestColumn>>

    let lots: Lots
    let closed: ClosedLots
    /// One for each award whose schedule was shown.
    private var schedules: [String: Vests] = [:]
    /// The awards whose schedule shows.
    var openSchedules: Set<String> = []
    private let defaults: UserDefaults

    /// A lot was opened: its id, and the table and the row it was opened in.
    var openLot: (String, any LotPlace) -> Void = { _, _ in }
    var onSelect: () -> Void = {}
    /// What the amounts are in, for a file.
    var currency: () -> String? = { nil }
    var lotMenu: ([FiguresRow<LotColumn>]) -> NSMenu? = { _ in nil }
    var closedMenu: ([FiguresRow<ClosedLotColumn>]) -> NSMenu? = { _ in nil }

    /// `lotChange` gives what a lot was before a change of a moment ago.
    init(
        defaults: UserDefaults,
        lotChange: @escaping (FiguresRow<LotColumn>) -> String? = { _ in nil }
    ) {
        self.defaults = defaults
        lots = TableController(
            name: "holding.lots",
            columns: Self.columns(
                [
                    (.acquired, .text, 132), (.shares, .amount, 70), (.costPerShare, .amount, 70),
                    (.costBasis, .amount, 78), (.value, .amount, 78), (.gain, .amount, 90),
                    (.totalReturn, .amount, 78), (.benchmark, .amount, 90), (.term, .text, 100),
                ], title: \.title, change: { $1 == .acquired ? lotChange($0) : nil }), fitted: true,
            defaults: defaults)
        closed = TableController(
            name: "holding.closed",
            columns: Self.columns(
                [
                    (.acquired, .text, 110), (.sold, .text, 110), (.shares, .amount, 80),
                    (.costBasis, .amount, 100), (.proceeds, .amount, 100), (.gain, .amount, 110),
                    (.term, .text, 70), (.washSale, .amount, 90), (.state, .text, 70),
                ], title: \.title), fitted: true, defaults: defaults)
        lots.linesPerRow = 2
        // Nine columns, which are to fit beside the sidebar and the accounts in the usual window.
        lots.table.intercellSpacing.width = 8
        setUp(lots, "Lots", rows: ("lot", "lots"))
        setUp(closed, "Closed Lots", rows: ("closed lot", "closed lots"))
        lots.rowMenu = { [weak self] in self?.lotMenu($0) }
        closed.rowMenu = { [weak self] in self?.closedMenu($0) }
        lots.onOpen = { [weak self] in self?.open($0, in: self?.lots) }
        lots.onPreview = { [weak self] in self?.open($0, in: self?.lots) }
    }

    private func setUp<Column: RawRepresentable<String>>(
        _ table: TableController<FiguresRow<Column>>, _ label: String,
        rows: (one: String, many: String)
    ) {
        table.table.setAccessibilityLabel(label)
        table.exportName = label
        offerRows(of: table)
        table.rowWords = rows
        table.isTotal = \.isTotal
        table.onSelect = { [weak self] _ in self?.onSelect() }
    }

    private func open<Column>(
        _ row: FiguresRow<Column>, in table: TableController<FiguresRow<Column>>?
    ) {
        guard let lot = row.lot, let table else { return NSSound.beep() }
        openLot(lot, table)
    }

    /// The vests of an award. Return on one that came opens its lot.
    func schedule(of award: Vesting.Award) -> Vests {
        if let table = schedules[award.id] { return table }
        let table = Vests(
            name: "holding.vests",
            columns: Self.columns(
                [
                    (.day, .text, 110), (.units, .amount, 80), (.status, .text, 140),
                    (.withheld, .amount, 120), (.delivered, .amount, 90), (.price, .amount, 100),
                    (.lot, .text, 110),
                ], title: \.title), fitted: true, defaults: defaults)
        setUp(table, "\(award.title) Vest Schedule", rows: ("vest", "vests"))
        table.onOpen = { [weak self, weak table] in self?.open($0, in: table) }
        table.onPreview = table.onOpen
        schedules[award.id] = table
        return table
    }

    /// Makes no column narrower than its figures and its heading, and answers how wide the table is
    /// then. The words under a figure may be cut: they are in the lot's details too.
    static func fit<Column: RawRepresentable<String>>(
        _ table: TableController<FiguresRow<Column>>, to rows: [FiguresRow<Column>],
        titles: [Column: String] = [:]
    ) -> CGFloat {
        for (column, title) in titles {
            table.table.tableColumn(withIdentifier: .init(column.rawValue))?.title = title
        }
        table.table.headerView?.needsDisplay = true
        let spacing = table.table.intercellSpacing.width
        return table.table.tableColumns.reduce(0) { total, column in
            guard !column.isHidden else { return total }
            guard let id = Column(rawValue: column.identifier.rawValue) else {
                return total + column.minWidth + spacing
            }
            let cells = rows.compactMap { row in row.cells[id].map { (row, $0) } }
            let words = cells.map { TextWidth.figure($1.text, bold: $0.isTotal) }
            let details = cells.compactMap { $1.detail.map { min(TextWidth.small($0), 104) } }
            let least = ([TextWidth.small(column.title) + 2] + words + details).max() ?? 0
            column.minWidth = least + TextWidth.margins
            return total + column.minWidth + spacing
        }
    }

    /// The selection stands in the table with the keyboard; in the others it is a trace.
    func hasKeyboard<Row>(_ table: TableController<Row>) -> Bool {
        table.isViewLoaded
            && (table.table.window?.firstResponder as? NSView)?.isDescendant(of: table.table)
                == true
    }

    private static func columns<Column: RawRepresentable<String>>(
        _ all: [(column: Column, kind: ColumnKind, width: CGFloat)], title: (Column) -> String,
        change: @escaping (FiguresRow<Column>, Column) -> String? = { _, _ in nil }
    ) -> [TableColumn<FiguresRow<Column>>] {
        all.map { column, kind, width in
            var made = TableColumn<FiguresRow<Column>>(column.rawValue, title(column), kind: kind) {
                row in
                guard let cell = row.cells[column] else { return CellContent() }
                // It comes first: a narrow column cuts the end, and the help has all of it.
                let change = change(row, column)
                let detail = [change, cell.detail].compactMap(\.self).joined(separator: " · ")
                return CellContent(
                    cell.text, secondary: detail.isEmpty ? nil : detail,
                    color: row.isQuiet ? .secondaryLabelColor : cell.tone.textColor,
                    copyText: cell.exact, help: change ?? cell.reason)
            }
            made.width = width
            made.leastWidth = 40
            return made
        }
    }
}

/// A table that shows the details of a lot beside its row.
@MainActor protocol LotPlace: AnyObject {
    func showLot(_ content: NSViewController)
}

extension TableController: LotPlace {
    func showLot(_ content: NSViewController) {
        if let row = selection.first { showPreview(content, for: row.id) }
    }
}

/// A row for VoiceOver: each figure with the name of its column.
extension FiguresRow {
    func spoken(_ titles: [(Column, String)]) -> String {
        titles.compactMap { column, title in
            guard let cell = cells[column], !cell.text.isEmpty else { return nil }
            let text =
                cell.text == Values.missing
                ? "not known" : cell.text.replacing("-", with: "minus ", maxReplacements: 1)
            return [title, text, cell.detail].compactMap(\.self).joined(separator: " ")
        }.joined(separator: ", ")
    }
}
