import PurserKit

extension HoldingLists {
    /// Lots, closed lots and vests as Export… writes them.
    func offerRows<Column: RawRepresentable<String>>(of table: TableController<FiguresRow<Column>>)
    {
        table.offerRows(counted: table.rowWords.many) { [weak self, weak table] in
            guard let self, let table else { return nil }
            return lines($0, of: table)
        }
    }

    /// These rows of a table, as paper and a file have them.
    func lines<Column: RawRepresentable<String>>(
        _ rows: [FiguresRow<Column>], of table: TableController<FiguresRow<Column>>,
        title: String? = nil
    ) -> ReportTable {
        // The benchmark's heading is its name.
        let rates = table.reportColumns.filter { Self.rates.contains($0.id) }
        return table.reportTable(
            title: title, rows: rows, currency: { _ in self.currency() },
            kind: { [one = table.rowWords.one] row, _ in row.isTotal ? "total" : one },
            parts: Dictionary(
                uniqueKeysWithValues: rates.map { ($0.id, [.period(of: $0.title)]) }),
            adjust: { column, row, cell in
                guard Self.rates.contains(column), let id = Column(rawValue: column) else { return }
                cell.setPeriod(of: row.cells[id])
            })
    }

    private static var rates: Set<String> {
        [LotColumn.totalReturn.rawValue, LotColumn.benchmark.rawValue]
    }
}
