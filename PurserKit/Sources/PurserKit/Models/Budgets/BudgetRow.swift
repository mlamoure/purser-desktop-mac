import Foundation

/// A row of the page's outline.
public struct BudgetRow: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// Spending, Income or Yearly lines.
        case section
        /// A category without a line of its own, over lines that have one.
        case heading
        case line(BudgetStatusLine)
        /// What a line has beside the lines under it.
        case rest
        case unbudgeted
        case total
    }

    public let id: String
    public let kind: Kind
    public let name: String
    /// "Monthly · seasonal"
    public var period = ""
    public var budget: Money?
    public var actual: Money?
    public var left: Money?
    public var state: String?
    public var tone: BudgetWords.Tone?
    /// "$9.73 a day"
    public var perDay: String?
    public var yearToDate: String?
    public var yearToDateIsOver = false
    public var notes: [String] = []
    /// The line this one is a part of, by name.
    public var parent: String?
    public var isIncome = false
    public var children: [BudgetRow]?

    init(_ id: String, _ kind: Kind, _ name: String) {
        self.id = id
        self.kind = kind
        self.name = name
    }

    public var line: BudgetStatusLine? { if case .line(let line) = kind { line } else { nil } }

    /// What is below zero is red for spending alone: more income than planned is good news.
    public var leftIsOver: Bool {
        left?.isNegative == true && !isIncome
    }

    /// The row in a sentence: the category, how it stands, its budget, the actual and what is left.
    public func spoken(_ values: Values) -> String {
        func amount(_ label: String, _ money: Money?) -> String? {
            money.map { "\(label) \(values.spokenMoney($0, currency: BudgetWords.currency))" }
        }
        var parts = [name, parent.map { "part of \($0)" }, state].compactMap(\.self)
        parts += [amount("budget", budget), amount("actual", actual), amount("left", left)]
            .compactMap(\.self)
        parts += [perDay, period.isEmpty ? nil : period, yearToDate.map { "year to date \($0)" }]
            .compactMap(\.self)
        return (parts + notes).joined(separator: ", ")
    }
}

/// Makes the outline of a status, in the order of the category tree.
public struct BudgetRows {
    let names: PathNames
    let values: Values
    let targets: [String: BudgetTarget]

    public init(names: PathNames, values: Values, targets: [String: BudgetTarget]) {
        self.names = names
        self.values = values
        self.targets = targets
    }

    public func sections(_ status: BudgetStatus, _ mode: BudgetView.Mode) -> [BudgetRow] {
        let spending = status.lines.filter { $0.kind == .expense }
        let income = status.lines.filter { $0.kind == .income }
        var spendingRows = tree(spending, in: "spending", status, mode)
        if status.unbudgeted.count > 0 { spendingRows.append(unbudgeted(status.unbudgeted)) }
        if !spending.isEmpty {
            spendingRows.append(total("spending", "Total spending", status.totals.expense))
        }
        var incomeRows = tree(income, in: "income", status, mode)
        if !income.isEmpty {
            incomeRows.append(total("income", "Total income", status.totals.income))
        }
        var sections = [
            section("spending", "Spending", spendingRows), section("income", "Income", incomeRows),
        ]
        if mode == .month {
            var yearly = section(
                "yearly", "Yearly lines", tree(status.yearlyLines, in: "yearly", status, mode))
            yearly.notes = [BudgetWords.yearlySection]
            sections.append(yearly)
        }
        return sections.filter { $0.children?.isEmpty == false }
    }

    private func section(_ id: String, _ name: String, _ rows: [BudgetRow]) -> BudgetRow {
        var row = BudgetRow(id, .section, name)
        row.children = rows
        return row
    }

    /// Each line with the lines that are a part of it under it, and what it has beside them. Lines
    /// side by side in one category that has no line get that category as their heading.
    func tree(
        _ lines: [BudgetStatusLine], in section: String, _ status: BudgetStatus,
        _ mode: BudgetView.Mode
    ) -> [BudgetRow] {
        let byParent = Dictionary(
            grouping: lines.sorted { $0.category < $1.category }, by: \.parent)
        func make(_ line: BudgetStatusLine) -> BudgetRow {
            var row = self.row(line, in: section, status, mode)
            var children = (byParent[line.category] ?? []).map(make)
            if let rest = line.everythingElse {
                var other = BudgetRow(
                    "\(row.id):rest", .rest, "Everything else in \(row.name)")
                other.budget = rest.budget
                other.actual = rest.actual
                other.left = rest.variance
                other.isIncome = row.isIncome
                children.append(other)
            }
            if !children.isEmpty { row.children = children }
            return row
        }
        var rows: [BudgetRow] = []
        for line in byParent[nil] ?? [] {
            let parts = line.category.split(separator: ".").dropLast()
            // A line straight under a root needs no heading.
            guard parts.count > 1 else {
                rows.append(make(line))
                continue
            }
            let path = parts.joined(separator: ".")
            let id = "\(section)/heading:\(path)"
            if rows.last?.id != id {
                var heading = BudgetRow(id, .heading, names.name(path))
                heading.children = []
                rows.append(heading)
            }
            rows[rows.count - 1].children?.append(make(line))
        }
        return rows
    }

    private func row(
        _ line: BudgetStatusLine, in section: String, _ status: BudgetStatus,
        _ mode: BudgetView.Mode
    ) -> BudgetRow {
        var row = BudgetRow("\(section)/\(line.category)", .line(line), names.name(line.category))
        let isSeasonal =
            line.period == .monthly && targets[line.category]?.now.monthAmounts != nil
        row.period = line.period.label + (isSeasonal ? " · seasonal" : "")
        row.budget = line.budget
        row.actual = line.actual
        row.left = line.left
        let state = BudgetWords.state(line.state, line.kind)
        row.state = state?.words
        row.tone = state?.tone
        row.perDay = line.perDay.map { "\(values.budgetMoney($0)) a day" }
        if mode == .month, let words = line.yearToDateWords(values) {
            row.yearToDate = words.words
            row.yearToDateIsOver = words.isOver
        }
        row.notes = line.notes(start: status.start, end: status.end, names: names, values: values)
        row.parent = line.parent.map(names.name)
        row.isIncome = line.kind == .income
        return row
    }

    private func unbudgeted(_ unbudgeted: BudgetStatus.Unbudgeted) -> BudgetRow {
        var row = BudgetRow("spending:unbudgeted", .unbudgeted, "Not in this budget")
        row.actual = unbudgeted.total
        let first = unbudgeted.categories.prefix(3)
        let more = unbudgeted.count - first.count
        row.notes = [
            first.map { "\(names.name($0.category)) \(values.budgetMoney($0.actual))" }
                .joined(separator: ", ") + (more > 0 ? ", and \(more) more" : "")
        ]
        return row
    }

    private func total(_ section: String, _ name: String, _ side: BudgetStatus.Side) -> BudgetRow {
        var row = BudgetRow("\(section):total", .total, name)
        row.budget = side.budget
        row.actual = side.actual
        row.left = side.left
        row.isIncome = section == "income"
        return row
    }
}
