import AppKit
import PurserKit

extension SpendingPage: Reporting {
    /// The table in front: where it went by category or by payee.
    var report: ReportOffer? {
        // The figures of an earlier choice are not those of the period that is named.
        guard !model.rows.isEmpty, !model.isStale(model.query.view), !model.figuresAreStale
        else { return nil }
        return ReportOffer("\(pageTitle) by \(model.query.view == .payees ? "Payee" : "Category")")
        { [self] _ in
            Report(
                title: pageTitle,
                details: [
                    [model.query.view.title, model.periodWords].compactMap(\.self)
                        .joined(separator: " · "),
                    model.pageFilter.words(model.filterOptions, session.values),
                    Report.words(forSearch: model.search),
                ].compactMap(\.self), figures: model.tiles.map { Report.Figure($0) },
                tables: [
                    lines(
                        closing: [
                            model.query.view == .payees ? model.leftOut : nil, model.adjustments,
                        ].compactMap(\.self))
                ])
        }
    }

    /// Every line of the table in front, or these rows of it.
    func lines(
        _ rows: [SpendingRow]? = nil, of table: Table? = nil, closing: [String] = []
    ) -> ReportTable {
        (table ?? self.table).reportTable(
            rows: rows, closing: closing, skips: { $0.kind == .note },
            currency: { _ in SpendingRow.currency },
            kind: { row, isOpen in
                switch row.kind {
                case .total: "total"
                case .payee: "payee"
                // Its amount has those of the lines under it.
                case .category: isOpen ? "subtotal" : "category"
                case .own: "category"
                case .note: nil
                }
            },
            adjust: { column, row, cell in
                guard column == "change" else { return }
                // The words are a sentence; a file has the figure.
                cell.copied = row.difference?.string ?? ""
                cell.isFigure = true
            })
    }
}
