import AppKit
import PurserKit
import SwiftUI

/// The page's two lists of transactions. They belong to the page and not to its views, so that a selection
/// outlives a redraw and the page's commands can ask for it.
@MainActor final class OverviewTables {
    let coming: TableController<OverviewRow>
    let recent: TableController<OverviewRow>

    var go: (Route) -> Void = { _ in }
    var openInNewWindow: (Route) -> Void = { _ in }
    var onSelect: () -> Void = {}

    private let values: () -> Values
    private let comingChanges: ChangingRows
    private let recentChanges: ChangingRows

    init(values: @escaping () -> Values, defaults: UserDefaults) {
        self.values = values
        let comingChanges = ChangingRows(values, .monthAndDay)
        let recentChanges = ChangingRows(values, .medium)
        (self.comingChanges, self.recentChanges) = (comingChanges, recentChanges)
        coming = TableController(
            name: "overview.coming", columns: Self.comingColumns(values, comingChanges.change),
            fitted: true, defaults: defaults)
        recent = TableController(
            name: "overview.recent", columns: Self.recentColumns(values, recentChanges.change),
            fitted: true, defaults: defaults)
        coming.table.headerView = nil
        coming.linesPerRow = 2
        coming.exportName = "Coming up"
        recent.exportName = "Recent transactions"
        coming.table.setAccessibilityLabel("Coming up")
        recent.table.setAccessibilityLabel("Recent transactions")
        for (table, changes) in [(coming, comingChanges), (recent, recentChanges)] {
            changes.table = table
            table.spoken = { row in
                [
                    row.spoken(values(), withCategory: changes === recentChanges),
                    changes.change(row),
                ].compactMap(\.self).joined(separator: ", ")
            }
            table.typeSelect = \.name
            table.onOpen = { [weak self] in self?.open($0) }
            table.onSelect = { [weak self] _ in self?.onSelect() }
            table.rowMenu = { [weak self] in self?.menu(for: $0) }
        }
        recent.onPreview = { [weak self] in self?.preview($0) }
    }

    // MARK: Rows

    func show(coming rows: [OverviewRow]) { comingChanges.show(rows) }
    func show(recent rows: [OverviewRow]) { recentChanges.show(rows) }

    func expect(_ notice: ChangeNotice) {
        for list in [comingChanges, recentChanges] { list.expect(notice) }
    }

    /// The next rows only catch up with what changed while the page was away.
    func catchUp() {
        for list in [comingChanges, recentChanges] { list.catchUp() }
    }

    /// The same rows in another region's formats.
    func showAgain() {
        for table in [coming, recent] where !table.given.isEmpty { table.setRows(table.given) }
    }

    // MARK: Actions

    /// The one selected row of the list that has the keyboard.
    var focusedRow: OverviewRow? {
        for table in [recent, coming] {
            guard let view = table.table.window?.firstResponder as? NSView,
                view.isDescendant(of: table.table)
            else { continue }
            return table.selection.count == 1 ? table.selection[0] : nil
        }
        return nil
    }

    private func route(_ row: OverviewRow) -> Route? {
        row.accountID.map { .account($0, transaction: row.id) }
    }

    /// The schedule a row comes from, at the occurrence that is still expected.
    func schedule(of row: OverviewRow) -> Route? {
        row.scheduleID.map { .schedule($0, occurrence: row.isExpected ? row.day?.iso : nil) }
    }

    func open(_ row: OverviewRow) { route(row).map(go) }

    private func menu(for rows: [OverviewRow]) -> NSMenu? {
        guard rows.count == 1, let route = route(rows[0]) else { return nil }
        let menu = NSMenu()
        menu.addItem(ActionItem("Open in Register") { [weak self] in self?.go(route) })
        menu.addItem(
            ActionItem("Open in New Window") { [weak self] in self?.openInNewWindow(route) })
        if let schedule = schedule(of: rows[0]) {
            menu.addItem(ActionItem("Go to Schedule") { [weak self] in self?.go(schedule) })
        }
        return menu
    }

    /// A split's lines.
    private func preview(_ row: OverviewRow) {
        guard !row.split.isEmpty else { return NSSound.beep() }
        let content = NSHostingController(
            rootView: SplitPreview(row: row).environment(\.values, values()))
        recent.showPreview(content, for: row.id)
    }

    // MARK: Columns

    private static func comingColumns(
        _ values: @escaping () -> Values, _ change: @escaping (OverviewRow) -> String?
    ) -> [TableColumn<OverviewRow>] {
        var date = TableColumn<OverviewRow>("date", "Date", kind: .date) {
            CellContent(
                $0.day.map { values().day($0, .monthAndDay) } ?? Values.missing,
                copyText: $0.day?.iso)
        }
        date.width = 60
        return [
            date,
            TableColumn("payee", "Payee") {
                payee($0, $0.account, change)
            }, amount(values),
        ]
    }

    private static func recentColumns(
        _ values: @escaping () -> Values, _ change: @escaping (OverviewRow) -> String?
    ) -> [TableColumn<OverviewRow>] {
        [
            TableColumn("date", "Date", kind: .date, sortable: true) {
                CellContent(
                    $0.day.map { values().day($0, .medium) } ?? Values.missing,
                    copyText: $0.day?.iso)
            },
            TableColumn("payee", "Payee", sortable: true) {
                payee($0, $0.detail, change)
            },
            TableColumn("category", "Category", sortable: true) { row in
                CellContent(
                    row.category ?? (row.needsReview ? "" : Values.missing),
                    secondary: row.marks.isEmpty ? nil : row.marks.joined(separator: " · "),
                    help: row.splitText(values()))
            },
            TableColumn("account", "Account", sortable: true) { CellContent($0.account) },
            amount(values, sortable: true),
        ]
    }

    /// First what changed: the end is what a narrow column cuts.
    private static func payee(
        _ row: OverviewRow, _ detail: String?, _ change: (OverviewRow) -> String?
    ) -> CellContent {
        let change = change(row)
        let words = [change, detail].compactMap(\.self)
        let help = [change, row.schedule].compactMap(\.self)
        return CellContent(
            row.name, secondary: words.isEmpty ? nil : words.joined(separator: " · "),
            help: help.isEmpty ? nil : help.joined(separator: "\n"))
    }

    private static func amount(
        _ values: @escaping () -> Values, sortable: Bool = false
    ) -> TableColumn<OverviewRow> {
        TableColumn("amount", "Amount", kind: .amount, sortable: sortable) { row in
            CellContent(
                row.amountText(values()),
                color: row.amount.map { $0.isNegative ? .readableRed : nil }
                    ?? .secondaryLabelColor,
                copyText: row.amount?.string)
        }
    }
}

/// The rows of one list, and which of them changed a moment ago.
@MainActor private final class ChangingRows {
    weak var table: TableController<OverviewRow>?
    private let values: () -> Values
    private let style: Values.DayStyle
    private let glow = RowGlow<OverviewRow>()
    private var shown: [OverviewRow] = []
    private var isCatchingUp = true

    /// `style` is how the list writes a day.
    init(_ values: @escaping () -> Values, _ style: Values.DayStyle) {
        (self.values, self.style) = (values, style)
        glow.follow { [weak self] in self?.table?.glow($0, isLit: $1) }
    }

    func show(_ rows: [OverviewRow]) {
        if rows == shown { return }
        let old = shown
        shown = rows
        table?.setRows(rows)
        if isCatchingUp {
            isCatchingUp = false
        } else {
            glow.apply(old: old, new: rows, notice: nil) { $0.differs(from: $1) }
        }
    }

    func expect(_ notice: ChangeNotice) {
        if !isCatchingUp { glow.expect(notice, in: shown) }
    }

    func catchUp() { isCatchingUp = true }

    /// While a row glows with a change: the agent that made it, and what the row said before.
    func change(_ row: OverviewRow) -> String? {
        glow.state(of: row.id)?.words(now: row, values(), style)
    }
}

/// One of the page's lists, under what there is to say of it. Its words line up with the group's
/// heading, and its selection reaches a little past them.
///
/// The list is in the page from the start, hidden while it has no rows. Lists that came as they were
/// read would be in the window in that order, and Tab would go from one of them to the page's top.
struct GroupTable<Row: Identifiable & Sendable & Equatable, Notes: View>: View {
    let table: TableController<Row>
    let rows: [Row]
    /// Shows the rows, where that is more than handing them over.
    var show: (([Row]) -> Void)?
    @ViewBuilder let notes: Notes

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // A read that failed after an earlier one says so above the earlier one's rows.
            VStack(alignment: .leading, spacing: 10) { notes }
            FittedTable(table: table, rows: rows, show: show).padding(.horizontal, -10)
        }
    }
}

/// A list among SwiftUI views, as tall as its rows.
private struct FittedTable<Row: Identifiable & Sendable & Equatable>: NSViewControllerRepresentable
{
    let table: TableController<Row>
    let rows: [Row]
    let show: (([Row]) -> Void)?

    func makeNSViewController(context: Context) -> TableController<Row> { table }

    func updateNSViewController(_ table: TableController<Row>, context: Context) {
        if let show { show(rows) } else if table.given != rows { table.setRows(rows) }
        table.scrollView.isHidden = rows.isEmpty
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsViewController: TableController<Row>, context: Context
    ) -> CGSize? {
        CGSize(
            width: proposal.width ?? 400, height: rows.isEmpty ? 0 : nsViewController.fittedHeight)
    }
}

/// A split's lines, with the whole at the foot.
private struct SplitPreview: View {
    let row: OverviewRow

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 24, verticalSpacing: 6) {
            ForEach(Array(row.split.enumerated()), id: \.offset) { _, line in
                GridRow {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(line.name)
                        if line.isWaiting {
                            Text("Waiting for its bank transaction")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    AmountText(money: line.amount, currency: row.currency)
                        .gridColumnAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)
            }
            Divider()
            GridRow {
                Text(row.name).fontWeight(.semibold)
                AmountText(money: row.amount, currency: row.currency).fontWeight(.semibold)
            }
            .accessibilityElement(children: .combine)
        }
        .padding(16)
        .frame(minWidth: 240)
    }
}
