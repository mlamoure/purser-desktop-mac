import AppKit
import PurserKit

extension BillsPage: Reporting {
    /// The scheduled transactions under their accounts, with the occurrences of those that are
    /// open.
    var report: ReportOffer? {
        guard model.hasRead, !model.rows.isEmpty else { return nil }
        return ReportOffer(pageTitle, counted: "scheduled transactions") { [self] _ in
            Report(
                title: pageTitle,
                details: [model.status.label, Report.words(forSearch: model.search)]
                    .compactMap(\.self),
                tables: [
                    lines()
                ])
        }
    }

    /// Every line of the table, or these rows of it.
    func lines(_ rows: [BillsRow]? = nil) -> ReportTable {
        table.reportTable(
            rows: rows,
            // "Loading…" is about the screen.
            skips: { if case .note = $0.kind { true } else { false } },
            currency: { row in
                if case .account(let group) = row.kind { return group.account.currency }
                return row.schedule?.schedule.currency
            },
            kind: { row, _ in
                switch row.kind {
                case .account: "account"
                case .schedule: "scheduled transaction"
                case .occurrence, .past: "occurrence"
                case .matched: "heading"
                case .note: nil
                }
            },
            adjust: { column, row, cell in
                switch (column, row.kind) {
                case ("name", .occurrence(let occurrence, _)),
                    ("name", .past(let occurrence, _)):
                    cell.copied = occurrence.date.iso
                case ("due", .account(let group)): cell.copied = group.nextDue?.iso
                default: break
                }
            })
    }
}
