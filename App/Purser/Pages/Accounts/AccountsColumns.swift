import AppKit
import PurserKit

/// The columns of the Accounts page. A heading has a name and a total.
@MainActor
struct AccountsColumns {
    let session: AppSession
    /// What an account was before a change of a moment ago, and the agent that made it.
    var change: (ListedAccount) -> String? = { _ in nil }

    private var values: Values { session.values }

    var all: [TableColumn<AccountLine>] {
        var name = TableColumn<AccountLine>("name", "Account", sortable: true) { line in
            guard let account = line.account else {
                return CellContent(line.name, secondary: count(line), copyText: line.name)
            }
            return CellContent(
                line.name, view: AccountNameView(account, values, change: change(account)),
                copyText: line.name, help: change(account))
        }
        name.width = 260
        // At the window's minimum size a usual name still fits; the age of a sync gives way first.
        name.leastWidth = 175
        var path = TableColumn<AccountLine>("path", "Ledger Path", sortable: true, hidden: true) {
            CellContent($0.account?.path ?? "", color: .secondaryLabelColor)
        }
        path.width = 200
        var through = TableColumn<AccountLine>("through", "Synced Through", sortable: true) {
            CellContent($0.account?.syncedThrough(values) ?? "", color: .secondaryLabelColor)
        }
        through.width = 130
        through.leastWidth = 100
        var last = TableColumn<AccountLine>("last", "Last Synced", sortable: true) {
            CellContent(lastSynced($0), color: .secondaryLabelColor)
        }
        last.width = 230
        last.leastWidth = 95
        last.sortsUpFirst = false
        last.order = { a, b in moment(a).compare(moment(b)) }
        var balance = TableColumn<AccountLine>(
            "balance", "Balance", kind: .amount, sortable: true, cell: balance)
        balance.width = 110
        return [name, path, through, last, balance]
    }

    private func count(_ line: AccountLine) -> String? {
        guard case .heading(_, let count) = line.content else { return nil }
        return count.formatted(.number.locale(values.locale))
    }

    private func lastSynced(_ line: AccountLine) -> String {
        guard let account = line.account else { return "" }
        return switch session.sync?.lastSynced(account) {
        case .never?: "Not synced yet"
        case .at(let moment)?: values.timeAndAge(moment, now: .now)
        case nil: ""
        }
    }

    /// Never synced is before every sync, and without a bank before that.
    private func moment(_ line: AccountLine) -> Date {
        switch line.account.flatMap({ session.sync?.lastSynced($0) }) {
        case .at(let moment)?: moment
        case .never?: Date(timeIntervalSince1970: 0)
        case nil: .distantPast
        }
    }

    private func balance(_ line: AccountLine) -> CellContent {
        switch line.content {
        case .heading(.mixedCurrencies, _):
            return CellContent("Mixed currencies", color: .secondaryLabelColor)
        case .heading(.amount(let money, let currency), _):
            return amount(money, currency)
        case .account(let account):
            return amount(account.summary.balance, account.summary.currency)
        }
    }

    private func amount(_ money: Money?, _ currency: String) -> CellContent {
        CellContent(
            values.money(money, currency: currency),
            color: AmountStyle.plain.color(money, currency, values), copyText: money?.string)
    }
}
