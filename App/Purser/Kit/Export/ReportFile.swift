import Foundation
import PurserKit

/// A report's table as a CSV file: the columns that show, in their order, with the server's decimal
/// strings as they came and days as `YYYY-MM-DD`. A file has no symbols, no bold and no second line,
/// so what those say is in columns of its own.
enum ReportFile {
    /// Where the rows have memos and they are shown, the memos are a column of their own.
    static func csv(_ table: ReportTable, showsMemos: Bool) throws -> String {
        let memos = showsMemos ? table.memoColumn : nil
        var titles: [String] = []
        for (place, column) in table.columns.enumerated() {
            titles.append(column.title)
            if place == memos { titles.append("Memo") }
            titles += column.parts.map(\.title)
        }
        let hasCurrency = table.lines.contains { $0.currency != nil }
        if hasCurrency { titles.append("Currency") }
        let hasKinds = table.lines.contains { $0.row != nil }
        if hasKinds { titles.append("Row") }
        var rows: [[TableText.Cell]] = []
        rows.reserveCapacity(table.lines.count)
        for (place, line) in table.lines.enumerated() where !line.isPart {
            if place.isMultiple(of: 500) { try Task.checkCancellation() }
            var row: [TableText.Cell] = []
            row.reserveCapacity(titles.count)
            for (place, (column, cell)) in zip(table.columns, line.cells).enumerated() {
                row.append(
                    .init(
                        text: cell.copied ?? cell.text,
                        isAmount: column.kind == .figure || cell.isFigure))
                if place == memos { row.append(.init(text: cell.memo ?? "")) }
                for part in column.parts {
                    row.append(.init(text: cell.parts[part.id] ?? "", isAmount: part.isFigure))
                }
            }
            if hasCurrency {
                // Not known is no code of a currency.
                let currency = line.currency == Values.unknownCurrency ? nil : line.currency
                row.append(.init(text: currency ?? ""))
            }
            if hasKinds { row.append(.init(text: line.row ?? "")) }
            rows.append(row)
        }
        return TableText.csv(titles: titles, rows)
    }

    /// Makes and writes it away from the main thread. The file is only touched once all of it is
    /// there, and it is readable by the person alone: it names payees and amounts.
    @concurrent static func write(_ table: ReportTable, showsMemos: Bool, to file: URL) async throws
    {
        let text = try csv(table, showsMemos: showsMemos)
        try Task.checkCancellation()
        try AuditModel.write(Data(text.utf8), to: file)
    }

    /// A name the save panel takes: a slash or a colon would name a folder.
    static func name(_ name: String) -> String {
        name.replacing("/", with: "-").replacing(":", with: "-")
    }
}
