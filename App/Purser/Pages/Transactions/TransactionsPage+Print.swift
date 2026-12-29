import AppKit
import PurserKit

extension TransactionRowsPage {
    /// The report of a list across accounts: each row is written as its own account's register
    /// writes it, with the account's name.
    func register(_ accounts: RowAccounts, picked: SelectionTotals.Picked)
        -> RegisterReport
    {
        // By the accounts there are, because the rows are still to be read.
        var places: [String: RegisterReport.Place] = [:]
        for account in accounts.accounts {
            places[account.path] = .init(
                context: accounts.context(path: account.path), account: RowAccounts.label(account))
        }
        return RegisterReport(
            columns: table.registerColumns(), places: places,
            usual: .init(context: accounts.context(path: "")), open: table.openRows,
            picked: picked)
    }
}

extension TransactionsPage: Reporting {
    /// Every transaction that the filters and the search match.
    var report: ReportOffer? {
        guard let model, model.accounts.isReady, let client = session.client,
            (model.total ?? 0) > 0
        else { return nil }
        let filters = model.filters
        var register = register(model.accounts, picked: picked())
        register.shown = { filters.shown($0) }
        let order = model.order
        var report = Report(
            title: pageTitle,
            details: [
                filters.rows.view.title,
                model.pageFilter.words(model.filterOptions(today: session.today), session.values),
                Report.words(forSearch: filters.rows.search),
            ].compactMap(\.self), tables: [])
        return ReportOffer(
            pageTitle, showsMemos: shown.showsMemos, counted: "transactions"
        ) { [register] progress in
            try await register.read(
                into: &report, client, query: filters.query, order: order, progress: progress)
            return report
        }
    }
}

extension SelectionPage: Reporting {
    /// The rows a link names, in the order they show in.
    var report: ReportOffer? {
        guard let model, model.accounts.isReady, let client = session.client,
            !table.rows.loaded.isEmpty
        else { return nil }
        let rows = table.rows.loaded.map(\.row)
        let picked = SelectionTotals.Picked.rows(Set(selectedRows.map(\.row.id)))
        let register = register(model.accounts, picked: picked)
        var report = Report(
            title: pageTitle, details: [model.selection.note].compactMap(\.self), tables: [])
        return ReportOffer(pageTitle, showsMemos: shown.showsMemos, counted: "transactions") { _ in
            let all = SelectionTotals.request(.rows(Set(rows.map(\.id))), query: [])
            let totals = try await client.get(all, as: SelectionTotals.self)
            let selected = try await register.totals(of: picked, client, query: [])
            report.tables = [
                try await register.table(rows, totals: totals, selected: selected)
            ]
            report.date(rows, register.usual.context.values)
            return report
        }
    }
}
