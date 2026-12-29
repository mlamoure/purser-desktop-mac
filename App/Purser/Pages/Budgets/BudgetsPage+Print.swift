import AppKit
import PurserKit

extension BudgetsPage: Reporting {
    var report: ReportOffer? {
        guard let budget = model.budget, let view = model.view, model.isCurrent,
            let status = model.status, !model.rows.isEmpty
        else { return nil }
        let period = view.label(values)
        return ReportOffer("\(budget.name) \(period)", counted: "lines") { [self] _ in
            Report(
                title: pageTitle, details: ["\(BudgetWords.choice(budget)) · \(period)"],
                figures: status.figures(view, values).map {
                    .init(
                        label: $0.label,
                        value: values.money($0.amount, currency: BudgetWords.currency),
                        detail: $0.hint)
                },
                tables: [
                    lines(
                        closing: status.warningWords(names: model.names, values: values)
                            + [status.adjustmentWords(values)].compactMap(\.self))
                ])
        }
    }

    /// Every line of the table, or these rows of it.
    func lines(_ rows: [BudgetRow]? = nil, closing: [String] = []) -> ReportTable {
        table.reportTable(
            rows: rows, closing: closing, currency: { _ in BudgetWords.currency },
            kind: { row, isOpen in
                switch row.kind {
                case .section: "section"
                case .heading: "heading"
                // Its amounts have those of the lines under it.
                case .line: isOpen ? "subtotal" : "line"
                case .rest: "rest of a line"
                case .unbudgeted: "unbudgeted"
                case .total: "total"
                }
            },
            adjust: { column, row, cell in
                // "$30.62 over" on paper, and the server's figure in a file.
                if column == "ytd" {
                    cell.copied = row.line?.yearToDate?.variance.string ?? ""
                } else if column == "state", row.state == nil, let perDay = row.line?.perDay {
                    cell.copied = "\(perDay.string) a day"
                }
            })
    }
}
