import PurserKit
import SwiftUI

/// What became of the import, and what to do next.
struct ImportResultStep: View {
    let outcome: ImportOutcome
    let tables: ImportResultTables
    let open: (ImportReport.Next.Place) -> Void
    let openAccount: (String) -> Void

    var body: some View {
        ImportScroll {
            switch outcome {
            case .report(let report): result(report)
            case .landed(let accounts):
                ImportNotice(
                    tone: .done, title: "The import went in",
                    text: "The connection dropped before Purser could say what it did, but "
                        + "everything this import was to add is in Purser now.")
                if !accounts.isEmpty { ImportList(table: tables.landed, rows: accounts) }
            }
        }
    }

    @ViewBuilder private func result(_ report: ImportReport) -> some View {
        ImportNotice(tone: .done, title: report.title, text: report.summary)
        if let checked = report.checked {
            section("Checked against Quicken") {
                Text(checked).fixedSize(horizontal: false, vertical: true)
                if !report.checks.isEmpty {
                    ImportList(table: tables.checks, rows: report.checks)
                    // A reason is a sentence, and no column of figures is wide enough for one.
                    ForEach(report.checks.filter { $0.reason != nil }) { check in
                        ImportLine(text: "\(check.name). \(check.reason ?? "")", isDone: false)
                    }
                    registers(report.checks)
                }
            }
        }
        if !report.next.isEmpty {
            section("What to do next") {
                ForEach(report.next) { next in
                    VStack(alignment: .leading, spacing: 1) {
                        Button(next.title) { open(next.place) }.buttonStyle(.link)
                        Text(next.detail.prefix(1).uppercased() + next.detail.dropFirst())
                            .font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        ImportDisclosure(title: "Every number, per account") {
            ImportList(table: tables.accounts, rows: report.accounts)
        }
    }

    @ViewBuilder private func registers(_ checks: [ImportReport.Check]) -> some View {
        ForEach(checks.filter { $0.account != nil }) { check in
            Button("Open Register of \(check.name)") { check.account.map(openAccount) }
                .buttonStyle(.link)
        }
    }

    private func section(
        _ title: String, @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

/// The tables of a result.
@MainActor
final class ImportResultTables {
    let checks: TableController<ImportReport.Check>
    let accounts: TableController<ImportReview.AccountLine>
    let landed: TableController<ImportReview.AccountLine>

    init(defaults: UserDefaults, openAccount: @escaping (String) -> Void) {
        typealias Check = ImportReport.Check
        var name = TableColumn<Check>("account", "Account") { CellContent($0.name, help: $0.name) }
        name.width = 160
        name.leastWidth = 130
        var place = TableColumn<Check>("where", "Where") { CellContent($0.place) }
        place.width = 124
        place.leastWidth = 118
        func amount(
            _ id: String, _ title: String, _ value: @escaping (Check) -> String
        ) -> TableColumn<Check> {
            var column = TableColumn<Check>(id, title, kind: .amount) { CellContent(value($0)) }
            column.width = 88
            column.leastWidth = 84
            return column
        }
        let columns = [
            name, place, amount("quicken", "Quicken") { $0.file },
            amount("purser", "Purser") { $0.purser },
            amount("difference", "Difference") { $0.difference },
        ]
        checks = TableController(
            name: "import.checks", columns: columns, fitted: true, defaults: defaults)
        checks.table.setAccessibilityLabel("Checked against Quicken")
        checks.spoken = {
            PaneTable<Check>.words(for: $0, in: columns) + ($0.reason.map { "; \($0)" } ?? "")
        }
        checks.onOpen = { $0.account.map(openAccount) }
        accounts = .importAccounts(
            "import.result", label: "Every number, per account", first: "File account",
            numbers: [
                "Imported", "Transfers", "One-sided", "Expected", "Already in Purser",
                "Left to feed",
            ], defaults: defaults)
        landed = .importAccounts(
            "import.landed", label: "In Purser", first: "File account", numbers: ["In Purser"],
            defaults: defaults)
    }
}
