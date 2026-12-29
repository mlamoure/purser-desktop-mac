import PurserKit

extension TaxController: Reporting {
    /// The year's figures and the three tables under each other. A file is the server's own, with
    /// every sale of the year: `TaxController+Commands.swift` writes it.
    var report: ReportOffer? {
        guard model.hasRead, !model.hasNoTaxable, !model.isStale,
            !model.unsoldIsStale, !model.soldIsStale,
            // Read to the end: a list that stops short would still have its totals.
            model.unsoldProblem == nil, model.soldProblem == nil, model.listsAreComplete,
            !model.unsoldRows.isEmpty || model.unsoldEmpty != nil,
            !model.soldRows.isEmpty || model.soldEmpty != nil,
            lists.turning.given == model.turningLong, lists.unsold.given == model.unsoldRows,
            lists.sold.given == model.soldRows,
            lists.all.contains(where: { !$0.given.isEmpty })
        else { return nil }
        let year = model.year.map { String($0) }
        var offer = ReportOffer(
            [place.reportName("Tax"), year].compactMap(\.self).joined(separator: " ")
        ) { [self] _ in
            Report(
                title: place.reportTitle,
                details: [
                    place.reportWords("Tax", groups: groups, year), model.leftOut, TaxModel.noTax,
                ].compactMap(\.self),
                figures: model.figures.map { Report.Figure($0.tile) }, tables: reportTables())
        }
        offer.isExported = false
        return offer
    }

    private func reportTables() -> [ReportTable] {
        var tables: [ReportTable] = []
        func add(
            _ table: TaxLists.Table, _ title: String, rows: [TaxModel.Row]? = nil,
            closing: String? = nil
        ) {
            guard !table.given.isEmpty else { return }
            tables.append(
                lists.lines(
                    rows, of: table, title: title, closing: [closing].compactMap(\.self)))
        }
        add(
            lists.turning, lists.turning.exportName,
            rows: model.showAllTurning == nil ? nil : everyTurning())
        add(lists.unsold, "Not Sold Yet · \(model.unsoldShown.title)", closing: model.excluded)
        add(lists.sold, model.soldTitle)
        return tables
    }

    /// Those too that the page keeps behind Show All. The page itself stays as it is.
    private func everyTurning() -> [TaxModel.Row] {
        model.showsEveryTurning = true
        defer { model.showsEveryTurning = false }
        return model.turningLong
    }
}
