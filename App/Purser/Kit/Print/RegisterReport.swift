import AppKit
import PurserKit

/// Makes a list of transactions into a report's table, away from the main thread: there can be
/// 50,000 of them. The cells say what the register's do (`RegisterColumns`).
struct RegisterReport: Sendable {
    /// What a row is written with, by the account it is on.
    struct Place: Sendable {
        var context: RegisterContext
        /// The account's name, in a list of several accounts.
        var account: String?
    }

    /// The columns that show, by their ids.
    var columns: [ReportColumn]
    var places: [String: Place]
    /// For a row on an account that is not in `places`.
    var usual: Place
    /// The split rows that are open.
    var open: Set<String>
    var picked: SelectionTotals.Picked
    /// A row as the list shows it.
    var shown: @Sendable (RegisterTransaction) -> RegisterTransaction = { $0 }

    @concurrent func table(
        _ rows: [RegisterTransaction], totals: SelectionTotals?, selected: SelectionTotals?
    ) async throws -> ReportTable {
        var lines: [ReportLine] = []
        lines.reserveCapacity(rows.count)
        for (number, row) in rows.enumerated() {
            if number.isMultiple(of: 500) { try Task.checkCancellation() }
            let place = row.accountPath.flatMap { places[$0] } ?? usual
            let isSelected =
                switch picked {
                case .rows(let ids): ids.contains(row.id)
                case .allExcept(let ids): !ids.contains(row.id)
                }
            let row = shown(row)
            let words = RegisterRowWords(row, in: place.context)
            lines.append(
                ReportLine(
                    cells: columns.map { cell($0.id, row, words, place) }, isSelected: isSelected,
                    currency: place.context.currency))
            guard open.contains(row.id) else { continue }
            for line in row.splitLines(place.context.names) {
                lines.append(
                    ReportLine(
                        cells: columns.map { cell($0.id, line, place.context) }, depth: 1,
                        isSelected: isSelected, isPart: true))
            }
        }
        let values = usual.context.values
        return ReportTable(
            columns: columns.map { column in
                var column = column
                if column.id == "amount" { column.parts = [Self.voided] }
                return column
            }, lines: lines, closing: totals.map { [Self.words($0, values)] } ?? [],
            selectedClosing: selected.map { [Self.words($0, values)] } ?? [],
            memoColumn: columns.firstIndex { $0.id == "payee" })
    }

    /// A voided row has no amount in a file, so that a sum is right; this says why.
    private static let voided = ReportColumn.Part(id: "voided", title: "Voided")

    /// `Total of 1,234 transactions: -$418.20 · 2 not added`
    static func words(_ totals: SelectionTotals, _ values: Values) -> String {
        let count = values.count(totals.count, "transaction", "transactions")
        let sum = totals.words(values)
        return sum.isEmpty ? count : "Total of \(count): \(sum)"
    }

    /// `Nov 13, 2026 to Dec 19, 2026`: the first and the last day of the rows.
    static func dates(of rows: [RegisterTransaction], _ values: Values) -> String? {
        guard let first = rows.map(\.date).min(), let last = rows.map(\.date).max() else {
            return nil
        }
        return values.range(DayRange(start: first, end: last))
    }

    private func cell(
        _ column: String, _ row: RegisterTransaction, _ words: RegisterRowWords, _ place: Place
    ) -> ReportCell {
        let (values, currency) = (place.context.values, place.context.currency)
        let quiet: ReportInk = words.isVoided ? .faint : .quiet
        switch column {
        case "cleared":
            guard let state = words.mark?.state else { return ReportCell() }
            // The marks of the screen, by shape: paper has no help tag and may have no colour.
            let (sign, ink): (String, ReportInk) =
                switch state {
                case .cleared: ("✓", .gain)
                case .pending: ("◐", .warning)
                case .notCleared: ("○", .quiet)
                }
            return ReportCell(text: sign, ink: ink, copied: state.words)
        case "date":
            return ReportCell(text: values.day(row.date), ink: quiet, copied: row.date.iso)
        case "payee":
            let tags = words.tags.map(\.label).joined(separator: " · ")
            return ReportCell(
                text: words.name, secondary: tags.isEmpty ? nil : tags, memo: words.secondLine,
                ink: words.isVoided ? .faint : .plain)
        case "category":
            return ReportCell(
                text: words.category,
                ink: words.isVoided ? .faint : words.isUncategorized ? .quiet : .plain)
        case "account":
            return ReportCell(text: place.account ?? "", ink: .quiet)
        case "amount":
            let voided = [Self.voided.id: words.isVoided ? "yes" : ""]
            if let was = row.void?.amount {
                return ReportCell(
                    text: values.money(was, currency: currency), ink: .faint, isStruck: true,
                    copied: "", parts: voided)
            }
            let color = AmountStyle(colorsGains: true).color(row.amount, currency, values)
            return ReportCell(
                text: words.amount, ink: words.isVoided ? .faint : ReportInk(color),
                isStruck: words.isVoided, copied: words.isVoided ? "" : row.amount?.string ?? "",
                parts: voided)
        case "balance":
            return ReportCell(
                text: words.balance ?? "", ink: .quiet, copied: row.balance?.string ?? "")
        default: return ReportCell()
        }
    }

    /// A line of a split, under its transaction.
    private func cell(
        _ column: String, _ line: RegisterSplitLine, _ context: RegisterContext
    ) -> ReportCell {
        switch column {
        case "payee":
            ReportCell(secondary: line.isWaiting ? RegisterSplitLine.waiting : nil)
        case "category": ReportCell(text: line.name, ink: .quiet)
        case "amount":
            ReportCell(
                text: context.values.money(line.amount, currency: context.currency), ink: .quiet)
        default: ReportCell()
        }
    }
}

extension TableController<RegisterItem> {
    /// The columns of a register's report. A balance is only there in the order that has one.
    func registerColumns(showsBalances: Bool = true) -> [ReportColumn] {
        reportColumns.filter { $0.id != "balance" || showsBalances }.map { column in
            var column = column
            // The sign's name is longer than the sign.
            if column.id == "cleared" { column.printedTitle = "" }
            return column
        }
    }

    /// The split rows that are open now.
    var openRows: Set<String> { Set(openPaths.compactMap { $0.count == 1 ? $0[0] : nil }) }
}

extension PageFilter {
    /// What it narrows a page to, in the words of its tokens.
    func words(_ options: FilterOptions, _ values: Values) -> String? {
        let words = tokens(options).map { self.words($0, options, values) }
        return words.isEmpty ? nil : words.joined(separator: " · ")
    }
}

extension Report {
    /// `Search: “coffee”`
    static func words(forSearch text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : "Search: “\(text)”"
    }
}

extension Report.Figure {
    init(_ tile: ChartTile) {
        self.init(label: tile.label, value: tile.value, detail: tile.detail)
    }
}
