import PurserKit

extension TaxLists {
    /// The selected lots or sales, with the columns that are shown and their exact figures. Export…
    /// is another file: the server's own, with every sale of the year.
    func offerRows() {
        for table in all {
            table.offerRows(counted: table.rowWords.many) { [weak self, weak table] in
                guard let self, let table else { return nil }
                return lines($0, of: table)
            }
        }
    }

    /// Every line of a table, or these rows of it.
    func lines(
        _ rows: [Row]? = nil, of table: Table, title: String? = nil, closing: [String] = []
    ) -> ReportTable {
        let isUnsold = table === unsold
        let facts: [TaxColumn] = [.bought, .shares]
        return table.reportTable(
            title: title, rows: rows, closing: closing,
            // A line under a holding that only opens its lots, or says they are on their way.
            skips: { $0.cells.count == 1 }, currency: { _ in self.currency(table) },
            kind: { [one = table.rowWords.one] row, _ in
                if row.isTotal { return "total" }
                guard isUnsold else { return one }
                return row.lot != nil ? "lot" : row.children == nil ? "not in a lot" : "holding"
            },
            // Two lots of one holding differ by what the page has under the name.
            parts: isUnsold
                ? [
                    TaxColumn.holding.rawValue: facts.map {
                        .init(id: $0.rawValue, title: $0.title, isFigure: $0 == .shares)
                    }
                ] : [:],
            adjust: { column, row, cell in
                guard isUnsold, column == TaxColumn.holding.rawValue else { return }
                for fact in facts { cell.parts[fact.rawValue] = row.cells[fact]?.exact }
            })
    }
}
