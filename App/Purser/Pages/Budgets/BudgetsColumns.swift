import AppKit
import PurserKit

/// The table's columns. Every word is the row's own.
@MainActor enum BudgetsColumns {
    static func make(
        values: Values, change: @escaping (BudgetRow) -> String?
    ) -> [TableColumn<BudgetRow>] {
        func amount(
            _ id: String, _ title: String, _ money: @escaping (BudgetRow) -> Money?,
            color: @escaping (BudgetRow) -> NSColor? = { _ in nil }
        ) -> TableColumn<BudgetRow> {
            var column = TableColumn<BudgetRow>(id, title, kind: .amount) { row in
                guard let money = money(row) else {
                    // What no line covers has no budget, which is not the same as nothing said.
                    let isMissing = row.kind == .unbudgeted && id == "budget"
                    return CellContent(
                        isMissing ? Values.missing : "", color: .secondaryLabelColor, copyText: "")
                }
                return CellContent(
                    values.money(money, currency: BudgetWords.currency), color: color(row),
                    copyText: money.string)
            }
            column.width = 84
            return column
        }

        var category = TableColumn<BudgetRow>("category", "Category") { row in
            let more = row.notes + [change(row)].compactMap(\.self)
            let words = more.isEmpty ? nil : more.joined(separator: " · ")
            return CellContent(
                row.name, secondary: words,
                color: row.kind == .rest ? .secondaryLabelColor : nil,
                help: words ?? (row.kind == .rest ? row.name : nil))
        }
        // Below this the table scrolls sideways instead of cutting every name.
        category.leastWidth = 170
        var period = TableColumn<BudgetRow>("period", "Period", kind: .custom) { row in
            CellContent(row.period, color: .secondaryLabelColor)
        }
        period.width = 124
        var state = TableColumn<BudgetRow>("state", "Status", kind: .custom) { row in
            CellContent(
                row.state ?? row.perDay ?? "",
                color: row.tone.map(color) ?? .secondaryLabelColor,
                help: row.state == nil ? nil : row.perDay)
        }
        state.width = 82
        var yearToDate = TableColumn<BudgetRow>("ytd", "Year to date", kind: .amount) { row in
            CellContent(
                row.yearToDate ?? "",
                color: row.yearToDateIsOver ? .readableRed : .secondaryLabelColor)
        }
        yearToDate.width = 102
        return [
            category, period, amount("budget", "Budget", \.budget),
            amount("actual", "Actual", \.actual),
            amount("left", "Left", \.left) { $0.leftIsOver ? .readableRed : nil },
            state, yearToDate,
        ]
    }

    static func explain(_ table: NSTableView) {
        table.tableColumn(withIdentifier: .init("left"))?.headerToolTip = BudgetWords.left
        table.tableColumn(withIdentifier: .init("ytd"))?.headerToolTip = BudgetWords.yearToDate
    }

    private static func color(_ tone: BudgetWords.Tone) -> NSColor {
        switch tone {
        case .negative: .readableRed
        case .warning: .readableOrange
        case .positive: .readableGreen
        }
    }
}
