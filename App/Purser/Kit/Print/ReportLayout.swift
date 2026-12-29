import CoreGraphics
import Foundation
import Synchronization

/// Puts a report on pages: how wide each column is, which rows are on which page, and what stands
/// above and below them.
///
/// Every cell is measured once, when it is made. The pages follow the paper, its direction, the
/// scale and what the person chooses in the print panel, and are laid out again when one of them
/// changes. Nothing in it changes otherwise, so the print operation uses it on its own thread.
final class ReportLayout: Sendable {
    /// What the pages follow.
    struct Paper: Hashable, Sendable {
        /// What is left of the paper inside its margins.
        var size: CGSize
        /// The scale of Page Setup and the print panel, 1 for 100%.
        var scale: CGFloat = 1
        var choices = ReportChoices()
    }

    struct Page: Sendable {
        enum Part: Sendable {
            case head
            case running
            case title(Int)
            case columns(Int)
            /// A table, and one of its lines.
            case line(Int, Int)
            /// A table, and one of its closing sentences.
            case closing(Int, Int)
        }

        var parts: [(part: Part, y: CGFloat, height: CGFloat)] = []
    }

    struct Pages: Sendable {
        var pages: [Page]
        /// The page in the report's own points, before it is scaled to the paper.
        var size: CGSize
        /// The person's scale, and smaller where a table needs more width than the page has.
        var scale: CGFloat
        var columns: [[ClosedRange<CGFloat>]]
    }

    let report: Report
    let type = ReportType()
    let palette: ReportPalette
    private let tables: [Measured]
    private let last = Mutex<(paper: Paper, pages: Pages)?>(nil)

    static let gap: CGFloat = 12
    static let indent: CGFloat = 12
    /// Above and below the words of a row.
    static let room: CGFloat = 2.5
    private static let widestWords: CGFloat = 260
    private static let leastWords: CGFloat = 64

    /// The widths that a table's cells would like, by line and column.
    private struct Measured: Sendable {
        /// For each column, the widest text and the widest memo.
        var columns: [CGFloat]
        var memo: CGFloat = 0
        var cells: [Width]
        struct Width: Sendable {
            var text: Float = 0
            var secondary: Float = 0
        }
    }

    /// Measures every cell. It takes a second or two for the largest register, so it is done away
    /// from the main thread; it stops when its task is cancelled.
    init(_ report: Report, palette: ReportPalette) throws {
        self.report = report
        self.palette = palette
        tables = try report.tables.map { [type] in try Self.measure($0, type) }
    }

    private static func measure(_ table: ReportTable, _ type: ReportType) throws -> Measured {
        var known: [ReportType.Face: [String: Float]] = [:]
        func width(_ text: String, _ face: ReportType.Face) -> Float {
            if let width = known[face]?[text] { return width }
            let width = Float(type.width(text, face))
            known[face, default: [:]][text] = width
            return width
        }
        let count = table.columns.count
        var measured = Measured(
            columns: table.columns.map { type.width($0.heading, .column) }, cells: [])
        measured.cells.reserveCapacity(table.lines.count * count)
        let outline = outlineColumn(table)
        for (place, line) in table.lines.enumerated() {
            if place.isMultiple(of: 500) { try Task.checkCancellation() }
            let face = Self.face(line)
            let indent = Float(line.depth) * Float(Self.indent)
            for (column, cell) in line.cells.enumerated() {
                var size = Measured.Width()
                size.text = width(cell.text, face)
                if let words = cell.secondary { size.secondary = width(words, .small) }
                measured.cells.append(size)
                let before = column == outline ? indent : 0
                let isWords = table.columns[column].kind == .words
                let whole =
                    isWords && size.secondary > 0
                    ? size.text + between + size.secondary : max(size.text, size.secondary)
                measured.columns[column] = max(measured.columns[column], CGFloat(whole + before))
                if let memo = cell.memo {
                    measured.memo = max(measured.memo, CGFloat(width(memo, .small)))
                }
            }
        }
        return measured
    }

    /// Between a text and the quieter words after it.
    private static let between: Float = 6

    static func face(_ line: ReportLine) -> ReportType.Face {
        line.style == .row ? .body : .strong
    }

    /// The words that name a row stand in from the ones it is under.
    static func outlineColumn(_ table: ReportTable) -> Int? {
        table.columns.firstIndex { $0.kind == .words }
    }

    // MARK: Pages

    func pages(on paper: Paper) -> Pages {
        if let known = last.withLock({ $0?.paper == paper ? $0?.pages : nil }) { return known }
        let made = makePages(on: paper)
        last.withLock { $0 = (paper, made) }
        return made
    }

    private func makePages(on paper: Paper) -> Pages {
        let own = max(0.1, paper.scale)
        let width = max(100, paper.size.width / own)
        let needs = tables.indices.map { leastWidth(of: $0) }.max() ?? 0
        let fit = min(1, width / max(needs, 1))
        let scale = own * fit
        let size = CGSize(
            width: paper.size.width / scale, height: max(200, paper.size.height / scale))
        let columns = tables.indices.map {
            columnPlaces(of: $0, in: size.width, showsMemos: paper.choices.showsMemos)
        }
        var made = Pages(pages: [], size: size, scale: scale, columns: columns)
        made.pages = fill(made, paper.choices)
        return made
    }

    private func leastWidth(of table: Int) -> CGFloat {
        let columns = report.tables[table].columns
        let widths = zip(columns, tables[table].columns).map { column, width in
            column.kind == .words ? min(width, Self.leastWords) : width
        }
        return widths.reduce(0, +) + Self.gap * CGFloat(max(0, columns.count - 1))
    }

    /// Dates, signs and figures get the width of the widest; words share the rest, and break where
    /// it is too little.
    private func columnPlaces(
        of table: Int, in width: CGFloat, showsMemos: Bool
    ) -> [ClosedRange<CGFloat>] {
        let columns = report.tables[table].columns
        var widths = tables[table].columns
        if showsMemos, let memo = report.tables[table].memoColumn {
            widths[memo] = max(widths[memo], tables[table].memo)
        }
        let words = columns.indices.filter { columns[$0].kind == .words }
        var left = width - Self.gap * CGFloat(max(0, columns.count - 1))
        for column in columns.indices where columns[column].kind != .words {
            left -= widths[column]
        }
        let wanted = words.map { min(widths[$0], Self.widestWords) }
        let least = words.map { min(widths[$0], Self.leastWords) }
        let (all, few) = (wanted.reduce(0, +), least.reduce(0, +))
        for (place, column) in words.enumerated() {
            if all <= left {
                widths[column] = wanted[place] + (left - all) * wanted[place] / max(all, 1)
            } else {
                let part = all > few ? max(0, left - few) / (all - few) : 0
                widths[column] = least[place] + (wanted[place] - least[place]) * part
            }
        }
        var x: CGFloat = 0
        return widths.map { width in
            defer { x += width + Self.gap }
            return x...(x + width)
        }
    }

    // MARK: Filling them

    private func fill(_ made: Pages, _ choices: ReportChoices) -> [Page] {
        let bottom = made.size.height - footHeight
        var pages = [Page()]
        var y: CGFloat = 0
        func add(_ part: Page.Part, _ height: CGFloat) {
            pages[pages.count - 1].parts.append((part, y, height))
            y += height
        }
        /// A new page, with the heading of the table that goes on.
        func turn(_ table: Int?) {
            pages.append(Page())
            y = 0
            add(.running, runningHeight)
            if let table { add(.columns(table), columnsHeight) }
        }
        add(.head, headHeight(made.size.width))
        for (index, table) in report.tables.enumerated() {
            let shown = table.lines.indices.filter {
                !choices.selectedOnly || table.lines[$0].isSelected
            }
            // An empty table is left out where another one has something.
            if shown.isEmpty, report.tables.count > 1 { continue }
            let titleHeight = table.title == nil ? 0 : sectionHeight
            let heights = shown.map { height(of: $0, in: index, made, choices) }
            // A title and its columns are never alone at the foot of a page.
            if y + titleHeight + columnsHeight + (heights.first ?? 0) > bottom { turn(nil) }
            if table.title != nil { add(.title(index), titleHeight) }
            add(.columns(index), columnsHeight)
            for (place, line) in shown.enumerated() {
                var needed = heights[place]
                // Nor is the heading of a group.
                if table.lines[line].style == .heading, place + 1 < heights.count {
                    needed += heights[place + 1]
                }
                if y + needed > bottom { turn(index) }
                add(.line(index, line), heights[place])
            }
            for (place, words) in closing(of: index, choices).enumerated() {
                let height =
                    CGFloat(type.lines(words, .strong, width: made.size.width).count)
                    * type.height(.strong) + 2 * Self.room
                if y + height > bottom { turn(nil) }
                add(.closing(index, place), height)
            }
        }
        return pages
    }

    func closing(of table: Int, _ choices: ReportChoices) -> [String] {
        choices.selectedOnly
            ? report.tables[table].selectedClosing : report.tables[table].closing
    }

    private func height(
        of line: Int, in table: Int, _ made: Pages, _ choices: ReportChoices
    ) -> CGFloat {
        let count = report.tables[table].columns.count
        var most = type.height(.body)
        for column in 0..<count {
            let block = block(line, column, in: table, made, choices)
            most = max(most, block.height(type))
        }
        return most + 2 * Self.room
    }

    /// A cell's words in lines.
    struct Block {
        var text: [String]
        var secondary: [String] = []
        /// How far after the text the quieter words begin on the same line.
        var secondaryAt: CGFloat?
        var memo: [String] = []
        var x: ClosedRange<CGFloat>
        var face: ReportType.Face

        func height(_ type: ReportType) -> CGFloat {
            CGFloat(text.count) * type.height(face)
                + CGFloat((secondaryAt == nil ? secondary.count : 0) + memo.count)
                * type.height(.small)
        }
    }

    func block(
        _ line: Int, _ column: Int, in table: Int, _ made: Pages, _ choices: ReportChoices
    ) -> Block {
        let source = report.tables[table]
        let row = source.lines[line]
        let cell = row.cells[column]
        let measured = tables[table].cells[line * source.columns.count + column]
        let face = Self.face(row)
        let isWords = source.columns[column].kind == .words
        var x = made.columns[table][column]
        let isOutline = column == Self.outlineColumn(source)
        // The name of a group and the words with it go on over the cells that are empty.
        if isOutline {
            let next = row.cells.indices.first { $0 > column && !row.cells[$0].isEmpty }
            let end =
                next.map { made.columns[table][$0].lowerBound - Self.gap } ?? made.size.width
            x = x.lowerBound...max(x.upperBound, end)
        }
        if isOutline, row.depth > 0 {
            let before = min(CGFloat(row.depth) * Self.indent, (x.upperBound - x.lowerBound) / 2)
            x = (x.lowerBound + before)...x.upperBound
        }
        let room = x.upperBound - x.lowerBound + 0.5
        func broken(_ text: String, _ width: Float, _ face: ReportType.Face) -> [String] {
            if text.isEmpty { return [] }
            if CGFloat(width) <= room, !text.contains(where: \.isNewline) { return [text] }
            return type.lines(text, face, width: room)
        }
        var block = Block(text: broken(cell.text, measured.text, face), x: x, face: face)
        if let words = cell.secondary, !words.isEmpty {
            block.secondary = broken(words, measured.secondary, .small)
            let after = measured.text > 0 ? measured.text + Self.between : 0
            if isWords, block.text.count <= 1, CGFloat(after + measured.secondary) <= room {
                block.secondaryAt = CGFloat(after)
                // Words on their own still take a line.
                if block.text.isEmpty { block.secondaryAt = nil }
            }
        }
        if choices.showsMemos, let memo = cell.memo {
            block.memo = type.lines(memo, .small, width: room)
        }
        return block
    }

    // MARK: What stands around the rows

    var footHeight: CGFloat { type.height(.small) + 10 }
    var runningHeight: CGFloat { type.height(.small) + 8 }
    var columnsHeight: CGFloat { type.height(.column) + 2 * Self.room + 2 }
    var sectionHeight: CGFloat { type.height(.section) + 14 }

    /// The report's figures in rows, as many beside each other as fit.
    func figureRows(_ width: CGFloat) -> [[(figure: Report.Figure, x: CGFloat)]] {
        var rows: [[(figure: Report.Figure, x: CGFloat)]] = []
        var x: CGFloat = 0
        for figure in report.figures {
            let own = min(
                width,
                [
                    type.width(figure.label, .small), type.width(figure.value, .figure),
                    type.width(figure.detail ?? "", .small),
                ].max() ?? 0)
            if rows.isEmpty || x + own > width {
                rows.append([])
                x = 0
            }
            rows[rows.count - 1].append((figure, x))
            x += own + 24
        }
        return rows
    }

    var figureRowHeight: CGFloat {
        let hasDetails = report.figures.contains { $0.detail?.isEmpty == false }
        return type.height(.small) * (hasDetails ? 2 : 1) + type.height(.figure) + 6
    }

    func detailLines(_ width: CGFloat) -> [String] {
        report.details.flatMap { type.lines($0, .body, width: width) }
    }

    func headHeight(_ width: CGFloat) -> CGFloat {
        CGFloat(type.lines(report.title, .title, width: width, most: 3).count)
            * type.height(.title) + 2
            + CGFloat(detailLines(width).count) * type.height(.body) + 8
            + CGFloat(figureRows(width).count) * figureRowHeight
    }
}
