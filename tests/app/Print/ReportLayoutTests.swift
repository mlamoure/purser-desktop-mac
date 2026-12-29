import AppKit
import Testing

@testable import PurserKit

/// What a register's rows say on paper, and how rows of any length are put on pages.
@MainActor @Suite struct ReportLayoutTests {
    private let values = Values(locale: Locale(identifier: "en_US"), timeZone: .gmt)

    private func row(_ id: String, _ changes: [String: JSONValue]) throws -> RegisterTransaction {
        let row: [String: JSONValue] = [
            "id": .string(id), "date": "2026-12-10", "payee": "Contoso Coffee", "description": nil,
            "memo": nil, "status": "posted", "origin": "import", "amount": "-4.5000",
            "balance": "1200.0000", "account_path": "assets.checking",
            "category_path": "expenses.dining", "transfer_account_path": nil,
            "is_transfer": false, "needs_review": false, "clearing_status": "cleared",
            "clearing_date": "2026-12-11", "created_at": "2026-12-10T10:00:00Z",
        ]
        let whole = JSONValue.object(row.merging(changes) { $1 })
        return try Coding.decoder.decode(
            RegisterTransaction.self, from: Coding.encoder.encode(whole))
    }

    private func table(_ rows: [RegisterTransaction]) async throws -> ReportTable {
        let context = RegisterContext(
            accountPath: "assets.checking", currency: "USD", hasFeed: true,
            names: PathNames([
                (path: "expenses.dining", name: "Dining"), (path: "income.salary", name: "Salary"),
                (path: "expenses.taxes", name: "Taxes"),
            ]), values: values, today: LedgerDay("2026-12-13"))
        let kinds: [(String, ReportColumn.Kind)] = [
            ("cleared", .short), ("date", .short), ("payee", .words), ("category", .words),
            ("amount", .figure), ("balance", .figure),
        ]
        let report = RegisterReport(
            columns: kinds.map { ReportColumn(id: $0.0, title: $0.0.capitalized, kind: $0.1) },
            places: [:], usual: .init(context: context), open: ["split"],
            picked: .rows(["split"]))
        let totals = try Coding.decoder.decode(
            SelectionTotals.self,
            from: Data(
                (#"{"count":3,"totals":[{"currency":"USD","total":"2195.5000"}],"#
                    + #""without_amount":0}"#).utf8))
        return try await report.table(rows, totals: totals, selected: nil)
    }

    /// The register's own cell, for a row that was voided after it was posted and one that was not.
    @Test func whatIsVoidedIsStruckOnScreen() throws {
        let context = RegisterContext(
            accountPath: "assets.checking", currency: "USD", hasFeed: true,
            names: PathNames([(path: String, name: String)]()), values: values,
            today: LedgerDay("2026-12-13"))
        let amount = try #require(
            RegisterColumns.make(
                showsBalances: { true }, showsMemos: { false }, chip: { _ in nil }, onMark: { _ in }
            ).first { $0.id == "amount" })
        let changes: [[String: JSONValue]] = [
            ["amount": "0", "void": ["amount": "-4.5000", "note": "Twice"]],
            ["amount": "-4.5000", "status": "void"], ["amount": "-4.5000", "status": "pending"],
        ]
        let cells = try changes.map {
            amount.cell(RegisterItem(try row("a", $0), canWrite: true, in: context))
        }
        #expect(cells.map(\.isStruck) == [true, true, false])
        #expect(cells.allSatisfy { $0.text == "-$4.50" })
    }

    /// Without colour: a mark by its shape, money by its sign, a voided amount by its line.
    @Test func aRowSaysOnPaperWhatItSaysOnScreen() async throws {
        let table = try await table([
            row("plain", ["memo": "Beans"]),
            row(
                "split",
                [
                    "amount": "2400.0000", "category_path": nil, "split_lines": 2,
                    "split_account_path": "assets.checking", "clearing_status": "not_cleared",
                    "split_brief": [
                        ["target": "income.salary", "amount": "3100.0000"],
                        ["target": "expenses.taxes", "amount": "-700.0000"],
                    ],
                ]),
            row("void", ["amount": "0", "void": ["amount": "-4.5000", "note": "Twice"]]),
            // One that was still pending keeps its amount.
            row("void pending", ["amount": "-4.5000", "status": "void"]),
        ])
        #expect(table.lines.count == 6)
        let plain = table.lines[0].cells
        #expect(plain[0].text == "✓" && plain[0].copied == "cleared")
        #expect(plain[1].copied == "2026-12-10" && plain[2].memo == "Beans")
        #expect(plain[4].text == "-$4.50" && plain[4].copied == "-4.5000")
        #expect(plain[5].copied == "1200.0000")
        // An open split's lines stand under it, selected with it, and are in no file.
        #expect(table.lines[2...3].allSatisfy { $0.isPart && $0.isSelected && $0.depth == 1 })
        #expect(table.lines[2].cells[3].text == "Salary")
        #expect(table.lines[3].cells[4].text == "-$700.00")
        for line in table.lines[4...] {
            let void = line.cells
            #expect(void[4].isStruck && void[4].text == "-$4.50" && void[4].copied == "")
        }
        #expect(table.closing == ["Total of 3 transactions: $2,195.50"])
        let file = PrintHarness.rows(try ReportFile.csv(table, showsMemos: false))
        #expect(file.map { $0[4] } == ["Amount", "-4.5000", "2400.0000", "", ""])
        #expect(file.map { $0[5] } == ["Voided", "", "", "yes", "yes"])
    }

    private func layout(_ table: ReportTable) throws -> ReportLayout {
        try ReportLayout(
            Report(title: "Long", details: ["All"], tables: [table], printed: "Printed"),
            palette: ReportPalette())
    }

    /// Rows of one line to dozens: each is on one page, whole and once, in order, between the
    /// columns' names and the foot.
    @Test func noRowIsCutInTwo() throws {
        let memo = "A memo that goes on and on, "
        let table = ReportTable(
            columns: [
                ReportColumn(id: "payee", title: "Payee"),
                ReportColumn(id: "amount", title: "Amount", kind: .figure),
            ],
            lines: (0..<300).map { number in
                ReportLine(
                    cells: [
                        ReportCell(
                            text: "Row \(number)",
                            memo: String(repeating: memo, count: number * 7 % 90)),
                        ReportCell(text: "$\(number).00"),
                    ], style: number.isMultiple(of: 10) ? .heading : .row)
            }, closing: ["Total"], memoColumn: 0)
        let layout = try layout(table)
        for size in [CGSize(width: 540, height: 720), CGSize(width: 720, height: 540)] {
            let made = layout.pages(
                on: .init(size: size, choices: ReportChoices(showsMemos: true)))
            #expect(made.pages.count > 5)
            var lines: [Int] = []
            for page in made.pages {
                var bottom: CGFloat = 0
                var hasColumns = false
                var last: Int?
                for (part, y, height) in page.parts {
                    #expect(y >= bottom - 0.01, "nothing overlaps")
                    bottom = y + height
                    if case .columns = part { hasColumns = true }
                    if case .line(_, let line) = part {
                        #expect(hasColumns, "the columns are named on every page")
                        lines.append(line)
                        last = line
                    }
                }
                #expect(bottom <= made.size.height - layout.footHeight + 0.01)
                if let last, last != 299 {
                    #expect(table.lines[last].style != .heading, "a heading is with its rows")
                }
            }
            #expect(lines == Array(0..<300))
        }
    }

    /// A table that needs more than the paper has is made smaller until it fits.
    @Test func aWideTableFitsThePaper() throws {
        func table(_ columns: Int) -> ReportTable {
            ReportTable(
                columns: (0..<columns).map {
                    ReportColumn(id: "\($0)", title: "Figure \($0)", kind: .figure)
                },
                lines: [
                    ReportLine(
                        cells: (0..<columns).map { _ in ReportCell(text: "$1,234,567.89") })
                ])
        }
        let paper = ReportLayout.Paper(size: CGSize(width: 540, height: 720))
        let narrow = try layout(table(4)).pages(on: paper)
        #expect(narrow.scale == 1)
        let wide = try layout(table(16)).pages(on: paper)
        #expect(wide.scale < 0.7)
        let right = try #require(wide.columns[0].last?.upperBound)
        #expect(right * wide.scale <= 540.5)
    }
}
