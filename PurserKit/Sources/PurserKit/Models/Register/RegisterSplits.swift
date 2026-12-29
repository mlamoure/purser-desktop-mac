/// The lines of a split row, as its child rows show them.
public struct RegisterSplitLine: Hashable, Sendable {
    /// A category, or `To Savings` for a line that moves money to an account.
    public let name: String
    public let amount: Money
    /// An account line that no bank row matches yet.
    public let isWaiting: Bool

    /// What such a line says about itself.
    public static let waiting = "waiting for its bank transaction"
}

extension RegisterTransaction {
    /// The lines, largest first as the server sends them. Empty for a row that is no split.
    public func splitLines(_ names: PathNames) -> [RegisterSplitLine] {
        splitBrief.map {
            RegisterSplitLine(name: $0.name(names), amount: $0.amount, isWaiting: $0.unbacked)
        }
    }

    /// `Salary & wages +6`: the largest line that runs the row's way, and how many others.
    func splitLabel(_ names: PathNames) -> String {
        // Largest first, so the first that fits is the largest.
        let main =
            splitBrief.first { line in
                guard let amount, !amount.isZero, !line.amount.isZero else { return false }
                return line.amount.isNegative == amount.isNegative
            } ?? splitBrief.first
        // A row whose lines did not come with it.
        guard let main else { return "Split (\(splitLines))" }
        let others = splitBrief.count - 1
        return others > 0 ? "\(main.name(names)) +\(others)" : main.name(names)
    }
}

extension RegisterTransaction.SplitLine {
    func name(_ names: PathNames) -> String {
        guard target.hasPrefix("["), target.hasSuffix("]") else { return names.name(target) }
        let isFrom = !amount.isNegative && !amount.isZero
        return "\(isFrom ? "From" : "To") \(names.name(String(target.dropFirst().dropLast())))"
    }
}
