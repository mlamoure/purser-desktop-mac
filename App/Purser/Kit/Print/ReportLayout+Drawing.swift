import CoreGraphics
import Foundation

// Draws a page of a report, in a context whose y grows downwards.

extension ReportLayout {
    /// `number` counts from 1. The page's own top left corner is at the context's origin.
    func draw(page number: Int, on paper: Paper, in context: CGContext) {
        let made = pages(on: paper)
        guard made.pages.indices.contains(number - 1) else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.scaleBy(x: made.scale, y: made.scale)
        for (part, y, height) in made.pages[number - 1].parts {
            switch part {
            case .head: drawHead(made, y: y, in: context)
            case .running: drawRunning(made, y: y, in: context)
            case .title(let table):
                type.draw(
                    report.tables[table].title ?? "", .section, palette.color(.plain), x: 0,
                    y: y + height - type.height(.section) - 4, limit: made.size.width, in: context)
            case .columns(let table): drawColumns(of: table, made, y: y, height, in: context)
            case .line(let table, let line):
                draw(line, of: table, made, paper.choices, y: y, height, in: context)
            case .closing(let table, let place):
                let words = closing(of: table, paper.choices)[place]
                var top = y + Self.room
                for line in type.lines(words, .strong, width: made.size.width) {
                    type.draw(
                        line, .strong, palette.color(.plain), x: made.size.width, y: top,
                        side: .right, in: context)
                    top += type.height(.strong)
                }
            }
        }
        drawFoot(made, number, in: context)
    }

    private func drawHead(_ made: Pages, y: CGFloat, in context: CGContext) {
        let width = made.size.width
        var y = y
        for line in type.lines(report.title, .title, width: width, most: 3) {
            type.draw(line, .title, palette.color(.plain), x: 0, y: y, in: context)
            y += type.height(.title)
        }
        y += 2
        for line in detailLines(width) {
            type.draw(line, .body, palette.color(.quiet), x: 0, y: y, in: context)
            y += type.height(.body)
        }
        y += 8
        for row in figureRows(width) {
            for (figure, x) in row {
                type.draw(
                    figure.label, .small, palette.color(.quiet), x: x, y: y, limit: width,
                    in: context)
                type.draw(
                    figure.value, .figure, palette.color(.plain), x: x,
                    y: y + type.height(.small), limit: width, in: context)
                type.draw(
                    figure.detail ?? "", .small, palette.color(.quiet), x: x,
                    y: y + type.height(.small) + type.height(.figure), limit: width, in: context)
            }
            y += figureRowHeight
        }
    }

    /// On every page after the first: whose rows these are, in one line.
    private func drawRunning(_ made: Pages, y: CGFloat, in context: CGContext) {
        let words = ([report.title] + report.details).joined(separator: " · ")
        type.draw(
            words, .small, palette.color(.quiet), x: 0, y: y, limit: made.size.width, in: context)
    }

    private func drawColumns(
        of table: Int, _ made: Pages, y: CGFloat, _ height: CGFloat, in context: CGContext
    ) {
        for (column, x) in zip(report.tables[table].columns, made.columns[table]) {
            let isFigure = column.kind == .figure
            type.draw(
                column.heading, .column, palette.color(.quiet),
                x: isFigure ? x.upperBound : x.lowerBound, y: y + Self.room,
                side: isFigure ? .right : .left, limit: x.upperBound - x.lowerBound, in: context)
        }
        rule(at: y + height - 1, made, width: 0.75, in: context)
    }

    private func rule(at y: CGFloat, _ made: Pages, width: CGFloat, in context: CGContext) {
        context.setStrokeColor(palette.rule)
        context.setLineWidth(width)
        context.strokeLineSegments(between: [
            CGPoint(x: 0, y: y), CGPoint(x: made.size.width, y: y),
        ])
    }

    private func draw(
        _ line: Int, of table: Int, _ made: Pages, _ choices: ReportChoices, y: CGFloat,
        _ height: CGFloat, in context: CGContext
    ) {
        let source = report.tables[table]
        let row = source.lines[line]
        if row.style == .heading {
            context.setFillColor(palette.shade)
            context.fill(CGRect(x: 0, y: y, width: made.size.width, height: height))
        }
        for (column, cell) in row.cells.enumerated() {
            let isFigure = source.columns[column].kind == .figure
            let block = block(line, column, in: table, made, choices)
            let edge = isFigure ? block.x.upperBound : block.x.lowerBound
            let side: ReportType.Side = isFigure ? .right : .left
            var top = y + Self.room
            for words in block.text {
                type.draw(
                    words, block.face, palette.color(cell.ink), x: edge, y: top, side: side,
                    isStruck: cell.isStruck, in: context)
                top += type.height(block.face)
            }
            if let after = block.secondaryAt {
                type.draw(
                    block.secondary.first ?? "", .small, palette.color(.quiet), x: edge + after,
                    y: y + Self.room + type.height(block.face) - type.height(.small), in: context)
            } else {
                for words in block.secondary {
                    type.draw(
                        words, .small, palette.color(.quiet), x: edge, y: top, side: side,
                        in: context)
                    top += type.height(.small)
                }
            }
            for words in block.memo {
                type.draw(
                    words, .small, palette.color(.quiet), x: edge, y: top, side: side, in: context)
                top += type.height(.small)
            }
        }
        rule(at: y + height, made, width: 0.25, in: context)
    }

    private func drawFoot(_ made: Pages, _ number: Int, in context: CGContext) {
        let y = made.size.height - type.height(.small)
        type.draw(report.printed, .small, palette.color(.quiet), x: 0, y: y, in: context)
        type.draw(
            "Page \(number) of \(made.pages.count)", .small, palette.color(.quiet),
            x: made.size.width, y: y, side: .right, in: context)
    }
}
