import PurserKit

/// What a loan or a property adds to its page's report.
extension LoanPropertyPanel: AccountPanelReporting {
    /// The loan, once it is known how it is paid off. The path is the chart in figures, so it goes
    /// with the chart, which can be folded away.
    private var payoff: LoanPayoff? { loan?.terms == nil ? nil : loan?.payoff }

    var reportTables: [String] {
        guard payoff != nil else { return [] }
        return [LoanPayoff.comparisonTitle] + (layout.showsChart ? [LoanPayoff.pathTitle] : [])
    }

    func fill(_ report: inout Report) {
        let values = session.values
        if let payoff {
            var facts = payoff.facts(values)
            if let property = payoff.securedBy { facts.append("Secured by \(property.name)") }
            report.details.append(facts.joined(separator: " · "))
            report.figures += payoff.figures(values).map {
                var figure = Report.Figure($0)
                figure.detail = figure.detail?.replacing("\n", with: " · ")
                return figure
            }
            report.tables.append(payoff.comparisonTable(values))
            if layout.showsChart { report.tables.append(payoff.pathTable(values)) }
        } else if let model = property, let property = model.property {
            var facts = property.facts(values)
            if model.showsEquity, let equity = model.equity, let words = equity.equityWords(values)
            {
                let basis =
                    [equity.shareWords(values), equity.valueWords(values)]
                    + equity.loanWords(values, name: model.name).map {
                        "\($0.lead) \($0.name) \($0.owed)"
                    }
                report.figures.append(
                    .init(
                        label: "Equity", value: words,
                        detail: basis.compactMap(\.self).joined(separator: " · ")))
            } else if let line = property.equityLine(values) {
                facts.append(line)
            }
            report.details.append(facts.joined(separator: " · "))
        }
    }
}

extension LoanPayoff {
    static let comparisonTitle = "Payoff Comparison"
    static let pathTitle = "Payoff Schedule"

    /// The ways to pay from today, beside each other, as on the page.
    @MainActor func comparisonTable(_ values: Values) -> ReportTable {
        let once = whatIf?.onceAmount
        var columns = [
            ReportColumn(id: "way", title: "From today"),
            ReportColumn(id: "paid", title: paidHeading, kind: .figure),
            ReportColumn(id: "payoff", title: "Projected payoff", kind: .figure),
            ReportColumn(id: "interest", title: "Interest still to pay", kind: .figure),
            ReportColumn(
                id: "against", title: "Against required",
                parts: [
                    .init(id: "grows", title: "Balance grows"),
                    .init(id: "balloon", title: "Balloon", isFigure: true),
                    .init(id: "due", title: "Balloon due"),
                ]),
        ]
        // The page writes it after what is paid each time: in a file they are two figures.
        if once != nil {
            columns.insert(
                ReportColumn(id: "once", title: "One-time payment", kind: .figure), at: 2)
        }
        func figure(_ money: Money?) -> ReportCell {
            ReportCell(text: values.money(money, currency: currency), copied: money?.string ?? "")
        }
        let lines = rows(values).compactMap { row -> ReportLine? in
            guard let way = comparison.first(where: { $0.kind == row.id }) else { return nil }
            let balloon = curve(row.id)?.balloon
            // On paper these are the words under the way.
            let parts = [
                "grows": way.grows ? "yes" : "", "balloon": balloon?.amount.string ?? "",
                "due": balloon?.date.iso ?? "",
            ]
            let notes = [row.warning, row.balloon].compactMap(\.self).joined(separator: " ")
            var cells = [
                ReportCell(text: row.label, secondary: notes.isEmpty ? nil : notes),
                figure(way.paid),
                ReportCell(text: row.payoff, copied: way.payoff?.iso ?? ""),
                figure(way.interestToPay), ReportCell(text: row.against, parts: parts),
            ]
            if once != nil {
                cells.insert(row.id == "what_if" ? figure(once) : ReportCell(), at: 2)
            }
            return ReportLine(cells: cells, currency: currency)
        }
        return ReportTable(
            title: Self.comparisonTitle, columns: columns, lines: lines,
            closing: [scenarioSummary(values)].compactMap(\.self))
    }

    /// The line of a way to pay, by the way's name.
    private func curve(_ way: String) -> Curve? {
        switch way {
        case "required": curves.required
        case "scheduled": curves.scheduled
        case "what_if": curves.whatIf
        default: nil
        }
    }

    /// Each day of the server's projection, with what is owed then and the interest until then, for
    /// every way of the comparison. A way ends on its own payoff day.
    @MainActor func pathTable(_ values: Values) -> ReportTable {
        let ways = rows(values).compactMap { row -> (label: String, points: [LedgerDay: Point])? in
            guard let curve = curve(row.id) else { return nil }
            return (row.label, Dictionary(curve.points.map { ($0.date, $0) }) { $1 })
        }
        func figure(_ money: Money?, _ ink: ReportInk) -> ReportCell {
            guard let money else { return ReportCell() }
            return ReportCell(
                text: values.money(money, currency: currency), ink: ink, copied: money.string)
        }
        let days = Set(ways.flatMap(\.points.keys)).sorted()
        return ReportTable(
            title: Self.pathTitle,
            columns: [ReportColumn(id: "date", title: "Date", kind: .short)]
                // The names of the chart's lines.
                + ways.flatMap { way in
                    [
                        ReportColumn(id: way.label, title: way.label, kind: .figure),
                        ReportColumn(
                            id: "\(way.label) interest", title: "\(way.label), interest",
                            kind: .figure),
                    ]
                },
            lines: days.map { day in
                ReportLine(
                    cells: [ReportCell(text: values.day(day), ink: .quiet, copied: day.iso)]
                        + ways.flatMap { way in
                            [
                                figure(way.points[day]?.owed, .plain),
                                figure(way.points[day]?.interest, .quiet),
                            ]
                        }, currency: currency)
            }, closing: ["The balance owed on each day, and the interest since the loan began."])
    }
}
