import AppKit
import PurserKit

extension AccountsPage: Reporting {
    var report: ReportOffer? {
        guard table.table.numberOfRows > 0 else { return nil }
        return ReportOffer(pageTitle, counted: "accounts") { [self] _ in
            Report(
                title: pageTitle,
                details: [
                    filters.filter.words(AccountsFilter.options, session.values),
                    Report.words(forSearch: searched),
                ].compactMap(\.self),
                tables: [
                    lines()
                ])
        }
    }

    /// Every line of the table, or these rows of it.
    func lines(_ rows: [AccountLine]? = nil) -> ReportTable {
        let values = session.values
        return table.reportTable(
            rows: rows,
            currency: { line in
                switch line.content {
                case .account(let account): account.summary.currency
                case .heading(.amount(_, let currency), _): currency
                case .heading(.mixedCurrencies, _): nil
                }
            }, kind: { line, _ in line.isHeading ? "group" : "account" },
            adjust: { column, line, cell in
                guard let account = line.account else { return }
                switch column {
                case "name" where !account.badges.isEmpty:
                    cell.secondary = account.badges.joined(separator: ", ")
                case "last":
                    if case .at(let moment)? = session.sync?.lastSynced(account) {
                        cell.copied = values.isoDay(moment)
                    }
                default: break
                }
            })
    }
}

extension Values {
    /// The day of a moment, as a file has it.
    func isoDay(_ moment: Date) -> String {
        moment.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day())
    }
}
