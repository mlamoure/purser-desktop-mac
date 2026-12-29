import PurserKit

extension AllocationController: Reporting {
    /// The asset mix, with the holdings of each class that is open, and where each class sits.
    var report: ReportOffer? {
        guard model.hasRead, !model.isStale, !model.isEmpty, mix.isShowing(model.rows),
            !model.showsLocation || location.isShowing(model.locationRows(model.location))
        else { return nil }
        let tables = reportTables()
        guard !tables.isEmpty else { return nil }
        return ReportOffer(
            place.reportName("Allocation"), tables: tables.compactMap(\.title)
        ) { [self] _ in
            Report(
                title: place.reportTitle,
                details: [
                    place.reportWords(
                        "Allocation", groups: groups,
                        model.day.map { "as of \(session.values.day($0))" }),
                    model.targetWords.map {
                        [$0, model.targetNote].compactMap(\.self).joined(separator: ". ")
                    },
                ].compactMap(\.self), tables: reportTables())
        }
    }

    private func reportTables() -> [ReportTable] {
        var tables: [ReportTable] = []
        let currency = model.accounts.currency
        if !model.rows.isEmpty {
            tables.append(
                mix.table.reportTable(
                    title: mix.table.exportName,
                    closing: [model.unclassified?.title].compactMap(\.self),
                    currency: { _ in currency },
                    // The holdings of an open class are a part of it.
                    kind: { row, _ in
                        row.isTotal ? "total" : row.holding == nil ? "class" : "holding"
                    }))
        }
        if model.showsLocation, !model.locationRows(model.location).isEmpty {
            tables.append(
                location.table.reportTable(
                    title: "\(location.table.exportName) · \(model.location.title)",
                    currency: { _ in currency },
                    kind: { row, _ in row.isTotal ? "total" : "class" }))
        }
        return tables
    }
}
