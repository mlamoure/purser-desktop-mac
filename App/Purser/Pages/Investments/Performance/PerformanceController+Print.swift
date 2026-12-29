import PurserKit

extension PerformanceController: Reporting {
    /// The figures of the period, where the change came from and who did the work.
    var report: ReportOffer? {
        guard model.hasRead, !model.isStale, !model.breakdownIsStale,
            steps.isShowing(model.steps), breakdown.isShowing(model.breakdown),
            // Still on its way, unless it could not be read.
            !model.breakdown.isEmpty || model.breakdownProblem != nil
        else { return nil }
        let tables = reportTables()
        guard !tables.isEmpty else { return nil }
        return ReportOffer(
            place.reportName("Performance"), tables: tables.compactMap(\.title)
        ) { [self] _ in
            let compared = model.benchmarks.map(\.title).joined(separator: ", ")
            var details = [place.reportWords("Performance", groups: groups, model.days)]
            if !compared.isEmpty { details.append("Compared with \(compared)") }
            details += model.notices.map(\.text)
            return Report(
                title: place.reportTitle, details: details,
                figures: model.figures.map { Report.Figure($0.tile) }, tables: reportTables())
        }
    }

    private func reportTables() -> [ReportTable] {
        var tables: [ReportTable] = []
        let currency = model.accounts.currency
        let rate = BreakdownColumn.yourReturn
        if !model.steps.isEmpty {
            tables.append(
                steps.table.reportTable(
                    title: steps.table.exportName, currency: { _ in currency },
                    kind: { row, _ in row.isTotal ? "total" : "step" }))
        }
        if !model.breakdown.isEmpty {
            tables.append(
                breakdown.table.reportTable(
                    title: "\(breakdown.table.exportName) by \(model.grouping.title)",
                    closing: [model.breakdownNote].compactMap(\.self),
                    currency: { _ in currency },
                    kind: { row, _ in
                        row.isTotal ? "total" : model.grouping.title.lowercased()
                    }, parts: [rate.rawValue: [.period(of: rate.title)]],
                    adjust: { column, row, cell in
                        if column == rate.rawValue { cell.setPeriod(of: row.cells[rate]) }
                    }))
        }
        return tables
    }
}
