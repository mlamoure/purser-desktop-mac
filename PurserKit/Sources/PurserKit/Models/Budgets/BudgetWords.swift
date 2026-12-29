import Foundation

// The page's words: the web's, for figures that are the server's.

extension Values {
    /// January first, in the words of the person's language.
    public var monthNames: [String] { calendar(.gmt).standaloneMonthSymbols }

    func budgetMoney(_ money: Money?, sign: SignStyle = .automatic) -> String {
        self.money(money, currency: BudgetWords.currency, sign: sign)
    }
}

public enum BudgetWords {
    /// Budgets have one currency, the ledger's.
    public static let currency = "USD"

    public static let subtitle =
        "Targets for your categories, measured against what you actually spend and receive."
    public static let noBudgets =
        "A budget sets a monthly or yearly target for the categories you choose, and shows how "
        + "your actual spending and income compare. It only tracks: it never moves money."
    public static let agentCanHelp =
        "Your agent can also build one with you from your spending history: ask it to propose a "
        + "budget."
    public static let activeStays =
        "The active budget cannot be deleted. Archive it or make another budget active first."
    public static let missingAmount = "Enter an amount (0 or more)."
    public static let missingLine = "Choose a category and enter an amount."
    public static let yearly = "A yearly line is one amount for the whole calendar year."
    public static let yearlyToAdd =
        "A yearly line is one amount for the whole calendar year, for costs that come once or "
        + "twice a year."
    public static let yearlySection =
        "Judged on the whole year: amounts run from January 1 to the end of this month."
    public static let noLines = "No lines for this period yet."
    public static let left = "Budget less actual and scheduled bills still to come."
    public static let yearToDate =
        "Budget against actual from January 1 to the end of this month."

    public enum Tone: Hashable, Sendable { case negative, warning, positive }

    /// A line's state, or nil when there is nothing to say. More income than planned is good news,
    /// never an overage.
    public static func state(_ state: String, _ kind: BudgetKind) -> (words: String, tone: Tone)? {
        switch (state, kind) {
        case ("above_plan", _): ("Above plan", .positive)
        case ("over", .expense): ("Over", .negative)
        case ("projected_over", .expense): ("Projected over", .warning)
        default: nil
        }
    }

    /// A variance, the budget less the actual, as the word that goes with it.
    public static func variance(_ variance: Money, _ kind: BudgetKind) -> String {
        if variance.isZero { return "on budget" }
        return switch (kind, variance.isNegative) {
        case (.income, false): "below plan"
        case (.income, true): "above plan"
        case (.expense, false): "under"
        case (.expense, true): "over"
        }
    }

    /// The basis of a suggested amount.
    public static func basis(_ basis: String) -> String {
        if let match = basis.wholeMatch(of: /annualized_from_(\d+)_months/) {
            return "\(match.1) month\(match.1 == "1" ? "" : "s"), as a year"
        }
        return switch basis {
        case "median_month": "a typical month"
        case "scheduled_monthly_equivalent": "scheduled bills"
        case "trailing_12_months": "the last 12 months"
        default: basis.replacing("_", with: " ")
        }
    }

    /// A refusal that names a line of the batch ("line 1 (expenses.dining): …"), with the
    /// category's name in place of its path.
    public static func refusal(_ sentence: String, names: PathNames) -> String {
        guard
            let match = sentence.wholeMatch(
                of: /[Ll]ine \d+ \(([^)]+)\): (.*)/.dotMatchesNewlines())
        else { return sentence }
        return "\(names.name(String(match.1))): \(match.2)"
    }

    /// `Make active` and the rest ask in these words.
    public static func archive(_ budget: Budget) -> (title: String, detail: String) {
        (
            "Archive \(budget.name)?",
            "It leaves the list; you can restore it later."
                + (budget.isActive
                    ? " No budget will be active until you make another one active." : "")
        )
    }

    public static func delete(_ budget: Budget) -> (title: String, detail: String) {
        ("Delete \(budget.name) and all its lines?", "This cannot be undone.")
    }

    /// The choice a yearly line has: which year is the first without it.
    public static func removal(from year: Int) -> String {
        "Removing from \(year) drops its \(year) target too; from next year keeps it."
    }

    public static func seasonal(base: String) -> String {
        "Set a different amount for the months that differ, such as heating in winter. A blank "
            + "month uses \(base)."
    }

    public static func nameTaken(_ name: String) -> String {
        "Another budget is called \(name). Give this one a new name to restore it."
    }

    /// `Household budget (active)`.
    public static func choice(_ budget: Budget) -> String {
        budget.name
            + (budget.isActive ? " (active)" : budget.isArchived ? " (archived)" : "")
    }
}

extension BudgetStatusLine {
    /// "On budget", or "$30.62 over".
    public func yearToDateWords(_ values: Values) -> (words: String, isOver: Bool)? {
        guard let variance = yearToDate?.variance else { return nil }
        let word = BudgetWords.variance(variance, kind)
        if variance.isZero { return ("On budget", false) }
        return ("\(values.budgetMoney(variance, sign: .never)) \(word)", word == "over")
    }

    /// What the line says of itself: that it is judged apart, or covers a part of the period.
    public func notes(start: LedgerDay, end: LedgerDay, names: PathNames, values: Values)
        -> [String]
    {
        var notes: [String] = []
        if let carvedFrom {
            notes.append("Judged on its own, apart from \(names.name(carvedFrom))")
        }
        if let carvedOut, !carvedOut.isEmpty {
            notes.append("Leaves out \(carvedOut.map(names.name).joined(separator: ", "))")
        }
        if let coveredFrom {
            let from = coveredFrom > start ? "from \(values.month(coveredFrom))" : nil
            let to = coveredTo.flatMap { $0 < end ? "to \(values.month($0))" : nil }
            let span = [from, to].compactMap(\.self).joined(separator: " ")
            if !span.isEmpty { notes.append("Counts \(span) only") }
        }
        return notes
    }
}

extension BudgetView {
    /// `November 2026`, or `2026`.
    public func label(_ values: Values) -> String {
        mode == .year ? String(month.year) : values.month(month)
    }

    /// "This Month", or "This Year".
    public var currentLabel: String { mode == .year ? "This Year" : "This Month" }

    /// Where a change made on screen starts: "this month", or the month.
    public func applyLabel(_ values: Values) -> String {
        var view = self
        view.applyFrom = .period
        return view.effective(.monthly).map { values.month($0) } ?? "this month"
    }

    public func startLabel(_ values: Values) -> String {
        "the budget's start (\(values.month(startsOn)))"
    }

    /// What the choice means for the months before.
    public func applyWords(_ values: Values) -> String {
        if applyFrom == .start {
            return "Edits rewrite the budget for every month since it started."
        }
        if isCurrent {
            return "Edits count from \(values.month(today)) (a yearly line from \(today.year)); "
                + "earlier months keep their budget."
        }
        return "Edits count from \(applyLabel(values)) (a yearly line from "
            + "\(max(month.year, startsOn.year))), and amounts show what was in effect then; "
            + "earlier months keep their budget."
    }
}

/// One of the figures above the table.
public struct BudgetFigure: Hashable, Sendable, Identifiable {
    public let label: String
    /// Nil when the server sent none.
    public let amount: Money?
    public let hint: String
    public var isNegative = false
    public var id: String { label }
}

extension BudgetStatus {
    public func figures(_ view: BudgetView, _ values: Values) -> [BudgetFigure] {
        let spending = totals.expense
        let budgeted = { (side: Side) in values.budgetMoney(side.budget) }
        var figures = [
            BudgetFigure(
                label: "Spent", amount: spending.actual, hint: "of \(budgeted(spending)) budgeted")
        ]
        if (lines + yearlyLines).contains(where: { $0.kind == .income }) {
            figures.append(
                BudgetFigure(
                    label: "Income", amount: totals.income.actual,
                    hint: "of \(budgeted(totals.income)) planned"))
        }
        if paced {
            figures.append(
                BudgetFigure(
                    label: "Scheduled bills to come",
                    amount: spending.scheduledRemaining,
                    hint: "from scheduled transactions, this \(view.mode.rawValue)"))
        }
        let isOver = spending.left.isNegative
        var hint = paced ? "budget less spent and bills to come" : "budget less spent"
        if let perDay = spending.perDay, let days = spending.daysRemaining {
            hint = "\(values.budgetMoney(perDay)) a day for \(values.count(days, "day", "days"))"
        }
        figures.append(
            BudgetFigure(
                label: isOver ? "Over budget" : "Left to spend",
                amount: isOver ? spending.left.negated : spending.left, hint: hint,
                isNegative: isOver))
        return figures
    }

    public func warningWords(names: PathNames, values: Values) -> [String] {
        warnings.map {
            "The lines under \(names.name($0.category)) add up to "
                + "\(values.budgetMoney($0.allocated)), more than its "
                + "\(values.budgetMoney($0.budget))."
        }
    }

    /// Under the table: what no line or total has in it.
    public func adjustmentWords(_ values: Values) -> String? {
        guard let adjustments, adjustments.count > 0 else { return nil }
        let count = values.count(adjustments.count, "transaction", "transactions")
        return "Balance adjustments, never spending and in no line or total: "
            + "\(values.budgetMoney(adjustments.total)) (\(count))"
    }
}
