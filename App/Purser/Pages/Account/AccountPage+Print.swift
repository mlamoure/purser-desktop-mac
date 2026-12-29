import AppKit
import PurserKit

extension AccountPage: Reporting {
    /// The view in front: the register, or one of a brokerage account's own.
    var report: ReportOffer? {
        if let shownOwnView { return (shownOwnView as? any Reporting)?.report }
        guard let model, let account = model.account, let context = model.context,
            let client = session.client
        else { return nil }
        let panel = AccountPageLayout.isLong(account.type) ? panel?.reporting : nil
        let own = panel?.reportTables ?? []
        let hasRows = (model.total ?? 0) > 0
        guard hasRows || !own.isEmpty else { return nil }
        // Its name stands above it only where there are others.
        let title = own.isEmpty ? nil : "Transactions"
        let register = register(context, open: table.openRows, picked: picked())
        let query = model.filters.query(account: id, today: session.today)
        let order = model.order
        let head = head(account, model)
        return ReportOffer(
            "\(account.name) \(model.filters.view.title)", showsMemos: showsMemos,
            counted: "transactions", tables: (hasRows ? [title] : []).compactMap(\.self) + own
        ) { progress in
            var report = head
            if hasRows {
                try await register.read(
                    into: &report, client, query: query, order: order, progress: progress)
                report.tables[0].title = title
            }
            panel?.fill(&report)
            return report
        }
    }

    func register(
        _ context: RegisterContext, open: Set<String>, picked: SelectionTotals.Picked
    ) -> RegisterReport {
        RegisterReport(
            columns: table.registerColumns(showsBalances: shown.showsBalances), places: [:],
            usual: .init(context: context), open: open, picked: picked)
    }

    private func head(_ account: RegisterAccount, _ model: AccountPageModel) -> Report {
        let values = session.values
        var report = Report(
            title: account.name,
            details: [
                model.filters.view.title,
                model.pageFilter.words(model.filterOptions(today: session.today), values),
                Report.words(forSearch: model.filters.search),
            ].compactMap(\.self), tables: [])
        guard
            account.comparesBalances || account.type == "credit_card"
                || AccountPageLayout.isLong(account.type)
        else { return report }
        let summary = BalanceSummary(account, values: values, today: session.today)
        report.figures = [
            .init(label: summary.label, value: summary.balance, detail: summary.detail)
        ]
        if let online = summary.online {
            report.figures.append(
                .init(
                    label: "Online balance", value: online.balance ?? Values.missing,
                    detail: online.asOf))
        }
        report.details += [
            [summary.verdict?.words, summary.difference, summary.credit].compactMap(\.self)
                .joined(separator: " · ")
        ].filter { !$0.isEmpty }
        return report
    }
}

extension Report {
    /// Says which days its rows are of, after the view.
    mutating func date(_ rows: [RegisterTransaction], _ values: Values) {
        guard let dates = RegisterReport.dates(of: rows, values) else { return }
        if details.isEmpty { details = [dates] } else { details[0] += " · \(dates)" }
    }
}

extension RegisterReport {
    /// Reads every row that `query` lists, and puts them and their dates in the report.
    @MainActor func read(
        into report: inout Report, _ client: PurserClient, query: [(String, String)],
        order: RegisterOrder, progress: @escaping ReportOffer.Progress
    ) async throws {
        async let selected = totals(of: picked, client, query: query)
        let whole = try await WholeRegister.read(client: client, query: query, order: order) {
            await progress(ReportProgress(done: $0, total: $1))
        }
        report.tables = [
            try await table(whole.rows, totals: whole.totals, selected: try await selected)
        ]
        report.date(whole.rows, usual.context.values)
    }

    /// What the selected rows come to. The server adds; nil without a selection.
    func totals(
        of picked: SelectionTotals.Picked, _ client: PurserClient, query: [(String, String)]
    ) async throws -> SelectionTotals? {
        guard !picked.isEmpty else { return nil }
        return try await client.get(
            SelectionTotals.request(picked, query: query), as: SelectionTotals.self)
    }
}
