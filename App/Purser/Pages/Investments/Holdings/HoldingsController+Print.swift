import AppKit
import PurserKit

extension HoldingsController: Reporting {
    var report: ReportOffer? {
        guard model.hasRead, !model.isStale, !model.rows.isEmpty else { return nil }
        let account = place.account.map { session.title(of: .account($0, transaction: nil)) }
        return ReportOffer(
            [account, "Holdings"].compactMap(\.self).joined(separator: " "),
            counted: "holdings"
        ) { [self] _ in
            let choices = model.choices
            var words = [account == nil ? "Holdings by \(choices.grouping.title)" : "Holdings"]
            if case .group(let group) = model.scope { words.append(model.name(ofGroup: group)) }
            if let day = model.day { words.append("as of \(session.values.day(day))") }
            // The period is of some columns only.
            if shownColumns.contains(where: \.needsPeriod) {
                words.append(choices.period.label(session.values))
            }
            return Report(
                title: account ?? "Investments",
                details: [
                    words.joined(separator: " · "), Report.words(forSearch: model.search),
                ].compactMap(\.self), figures: model.tiles.map { Report.Figure($0) },
                tables: [lines(closing: [model.priceNotice].compactMap(\.self))])
        }
    }

    /// Every line of the table, or these rows of it. Accounts can be in several currencies.
    func lines(_ rows: [HoldingsRow]? = nil, closing: [String] = []) -> ReportTable {
        let rate = HoldingColumn.yourReturn
        return table.reportTable(
            rows: rows, closing: closing, skips: { $0.kind == .note }, currency: \.currency,
            kind: { row, _ in Self.kind(row) },
            parts: [rate.rawValue: [.period(of: rate.title)]],
            adjust: { column, row, cell in
                if column == rate.rawValue { cell.setPeriod(of: row.cells[rate]) }
            })
    }

    private static func kind(_ row: HoldingsRow) -> String? {
        switch row.kind {
        case .section: "group"
        case .account: "account"
        case .holding: "holding"
        case .lot: "lot"
        case .notInLot: "not in a lot"
        case .cash: "cash"
        case .unvested: "unvested"
        case .soldHoldings: "sold holdings"
        case .sold: "sold holding"
        case .total: "total"
        case .note: nil
        }
    }
}
