import Foundation

/// Rows as text for other apps: tab-separated for the clipboard, CSV for a file.
enum TableText {
    /// One cell, and whether it holds a figure, whose minus sign is no formula.
    struct Cell: Equatable {
        var text: String
        var isAmount = false
    }

    static func tabSeparated(_ rows: [[Cell]]) -> String {
        rows.map { row in
            row.map { cell in
                // A tab or a line end inside a cell would start another one.
                safe(cell).split(whereSeparator: { $0 == "\t" || $0.isNewline })
                    .joined(separator: " ")
            }.joined(separator: "\t")
        }.joined(separator: "\n")
    }

    /// With a byte-order mark and `\r\n`, as the server writes its own.
    static func csv(titles: [String], _ rows: [[Cell]]) -> String {
        let lines = [titles.map { Cell(text: $0) }] + rows
        return "\u{FEFF}"
            + lines.map { $0.map { quoted(safe($0)) }.joined(separator: ",") + "\r\n" }.joined()
    }

    /// The text a spreadsheet shows and never runs: what it would read as a formula starts with
    /// an apostrophe.
    static func safe(_ cell: Cell) -> String {
        let text = cell.text
        if cell.isAmount && isPlainFigure(text) { return text }
        let starts = "=+-@\t\r\n\u{FF1D}\u{FF0B}\u{FF0D}\u{FF20}"
        let first = text.first { $0 != " " && $0 != "\u{A0}" }
        guard let first, first.unicodeScalars.contains(where: starts.unicodeScalars.contains)
        else { return text }
        return "'" + text
    }

    /// A sign, digits, separators and a currency's sign, and nothing that could calculate.
    private static func isPlainFigure(_ text: String) -> Bool {
        let rest = text.first == "-" || text.first == "+" ? text.dropFirst() : text[...]
        return rest.contains(where: \.isNumber)
            && rest.allSatisfy {
                $0.isNumber || $0.isCurrencySymbol || ".,'\u{2019} \u{A0}\u{202F}".contains($0)
            }
    }

    private static func quoted(_ text: String) -> String {
        guard
            text.unicodeScalars.contains(where: {
                $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r"
            })
        else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
