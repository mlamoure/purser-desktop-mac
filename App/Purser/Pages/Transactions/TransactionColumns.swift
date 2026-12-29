import AppKit
import PurserKit

/// What the columns of a list across accounts ask for while they draw.
@MainActor final class TransactionTableState {
    var showsMemos = false
    /// What the AI answered about a row, in a sentence.
    var answer: ((RegisterItem) -> String?)?
    var accountName: ((RegisterItem) -> String?)?
    var onMark: ((RegisterItem) -> Void)?
    /// A recommended match, transfer or split.
    var chip: ((RegisterItem) -> NSView?)?
    /// What a row that glows said before, and the agent that changed it.
    var change: ((RegisterItem) -> String?)?
}

@MainActor enum TransactionColumns {
    /// Three columns of words share the smallest window; the payee keeps the most of it.
    private static let least: CGFloat = 60
    private static let leastPayee: CGFloat = 74

    /// A register's columns, with the account in place of its balance and the agent's sign.
    static func make(
        _ state: TransactionTableState, session: AppSession
    ) -> [TableColumn<RegisterItem>] {
        let register = RegisterColumns.make(
            showsBalances: { false }, showsMemos: { state.showsMemos }, chip: { state.chip?($0) },
            change: { state.change?($0) }, onMark: { state.onMark?($0) })
        var columns: [TableColumn<RegisterItem>] = []
        for column in register {
            switch column.id {
            case "balance":
                var account = TableColumn<RegisterItem>("account", "Account") { item in
                    guard item.line == nil, let name = state.accountName?(item) else {
                        return CellContent()
                    }
                    return CellContent(name, color: .secondaryLabelColor)
                }
                account.width = 165
                account.leastWidth = Self.least
                columns.append(account)
            case "payee": columns.append(answering(column, state))
            case "category":
                var category = column
                category.leastWidth = Self.least
                columns.append(category)
            default: columns.append(column)
            }
        }
        columns.append(
            AgentPin.column(
                session: session,
                thread: { session, item in
                    item.line == nil ? session.agent.pins.thread(ofTransaction: item.row.id) : nil
                }, label: { $0.words.name }))
        return columns
    }

    /// The payee with the AI's answer under it.
    private static func answering(
        _ payee: TableColumn<RegisterItem>, _ state: TransactionTableState
    ) -> TableColumn<RegisterItem> {
        var column = TableColumn<RegisterItem>(
            payee.id, payee.title, kind: payee.kind, sortable: payee.sortable
        ) { item in
            var cell = payee.cell(item)
            if item.line == nil, let answer = state.answer?(item) {
                cell.secondary = answer
                cell.help = [answer, cell.help].compactMap(\.self).joined(separator: "\n")
            }
            return cell
        }
        column.width = payee.width
        column.sortsUpFirst = payee.sortsUpFirst
        column.leastWidth = leastPayee
        return column
    }
}
