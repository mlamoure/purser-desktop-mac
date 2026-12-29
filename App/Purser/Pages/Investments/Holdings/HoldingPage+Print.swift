import AppKit
import PurserKit

extension HoldingPage: Reporting {
    /// The holding, with its lots and what else the page shows of it. On paper they stand under
    /// each other; a file has one of them.
    var report: ReportOffer? {
        guard model.hasRead, !model.lotsAreStale else { return nil }
        let tables = reportTables()
        guard !tables.isEmpty else { return nil }
        return ReportOffer(
            "\(model.symbol) Lots", tables: tables.compactMap(\.title)
        ) { [self] _ in
            let tables = reportTables()
            var details = [model.name, model.subtitle].compactMap(\.self)
            details += [model.lotsSubtitle, model.overCount].compactMap(\.self)
            if let gains = model.realizedGains {
                let figures = gains.tiles.map { "\($0.label) \($0.value)" }
                details.append(
                    "\(gains.title): \((figures + [gains.note]).joined(separator: " · "))")
            }
            return Report(
                title: model.symbol, details: details,
                figures: model.tiles.map { Report.Figure($0) }, tables: tables)
        }
    }

    /// The tables that show now: closed lots and vest schedules only where they were opened.
    private func reportTables() -> [ReportTable] {
        var tables: [ReportTable] = []
        let lots = model.lotRows
        if !lots.isEmpty { tables.append(lists.lines(lots, of: lists.lots, title: "Lots")) }
        let closed = model.closedLotRows
        if !closed.isEmpty {
            tables.append(lists.lines(closed, of: lists.closed, title: "Closed Lots"))
        }
        for award in model.vesting?.awards ?? [] where lists.openSchedules.contains(award.id) {
            tables.append(
                lists.lines(
                    award.rows, of: lists.schedule(of: award),
                    title: "\(award.title) Vest Schedule"))
        }
        return tables
    }
}
