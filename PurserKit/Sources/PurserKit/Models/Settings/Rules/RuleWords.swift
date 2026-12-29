import Foundation

/// A stored rule in words. A clause this app does not know stays as the server wrote it.
struct RuleSentence {
    let name: (String) -> String
    let currencies: Currencies
    let values: Values

    /// `bank text contains "ACME", money out → category Food`.
    func words(_ predicate: String, _ action: String) -> String {
        "\(when(predicate)) → \(then(action))"
    }

    func when(_ predicate: String) -> String {
        let clauses = Self.clauses(predicate)
        // An amount is in the currency of the accounts the rule is for.
        let currency = currencies.shared(by: clauses.flatMap(Self.accounts))
        var text = ""
        for part in clauses.map({ clause($0, currency) }) {
            // "on Checking" belongs to the clause before it.
            text += text.isEmpty ? part : part.hasPrefix("on ") ? " \(part)" : ", \(part)"
        }
        return text.isEmpty ? predicate : text
    }

    func then(_ action: String) -> String {
        if action == "-> a deleted category" { return "a deleted category" }
        if let match = action.wholeMatch(of: /-> payee (".*")/) {
            return "rename the payee to \(match.1)"
        }
        if let match = action.wholeMatch(of: /-> \[(.+)\]/) {
            return "transfer to \(name(String(match.1)))"
        }
        if let match = action.wholeMatch(of: /-> (.+)/) {
            return "category \(name(String(match.1)))"
        }
        if let match = action.wholeMatch(of: /link (.+) <-> (.+)/) {
            return "link transfers between \(name(String(match.1))) and \(name(String(match.2)))"
        }
        return action
    }

    /// The server's own sentence about a transfer rule, with its amount and its day in the
    /// person's form: it writes `exactly 45.0000` and `from 2026-10-28`.
    static func readable(_ sentence: String, currency: String, _ values: Values) -> String {
        sentence.replacing(/exactly (\d+\.\d+)/) { match in
            let amount = values.money(Money(String(match.1)), currency: currency)
            return "exactly \(amount)"
        }
        .replacing(/from (\d{4}-\d{2}-\d{2})$/) { match in
            "from \(values.day(LedgerDay(String(match.1))))"
        }
    }

    /// Splits at " AND " outside quotes: the text to look for may hold it.
    static func clauses(_ predicate: String) -> [String] {
        var parts = [""]
        var isQuoted = false
        var rest = predicate[...]
        while let character = rest.first {
            if !isQuoted, rest.hasPrefix(" AND ") {
                parts.append("")
                rest = rest.dropFirst(5)
                continue
            }
            if character == "\"" { isQuoted.toggle() }
            parts[parts.count - 1].append(character)
            rest = rest.dropFirst()
        }
        return parts.map(\.cleaned).filter { !$0.isEmpty }
    }

    private static let fields = [
        "payee": "payee", "description": "bank text", "payee_or_description": "payee or bank text",
    ]
    private static let modes = ["equals": "is", "prefix": "starts with", "contains": "contains"]
    private static let sizes = ["=": "is", ">=": "is at least", "<=": "is at most"]

    /// The paths in `account in a.x, a.y`; none in another clause.
    private static func accounts(_ clause: String) -> [String] {
        guard let match = clause.wholeMatch(of: /account in (.+)/) else { return [] }
        return match.1.split(separator: ", ").map { String($0).cleaned }
    }

    private func clause(_ clause: String, _ currency: String) -> String {
        switch clause {
        case "every row": return "every transaction"
        case "debit": return "money out"
        case "credit": return "money in"
        default: break
        }
        let names = Self.accounts(clause).map(name)
        if let last = names.last {
            guard names.count > 1 else { return "on \(last)" }
            return "on \(names.dropLast().joined(separator: ", ")) or \(last)"
        }
        if let match = clause.wholeMatch(
            of: /(payee_or_description|payee|description) (equals|prefix|contains) (".*")/),
            let field = Self.fields[String(match.1)], let mode = Self.modes[String(match.2)]
        {
            return "\(field) \(mode) \(match.3)"
        }
        if let match = clause.wholeMatch(of: /amount (=|>=|<=) (\S+)/),
            let size = Self.sizes[String(match.1)], let amount = Money(String(match.2))
        {
            return "amount \(size) \(values.money(amount, currency: currency))"
        }
        if let match = clause.wholeMatch(of: /on or after (\S+)/),
            let day = LedgerDay(String(match.1))
        {
            return "from \(values.day(day))"
        }
        if let match = clause.wholeMatch(of: /a leg's payee is (".*") or an alias/) {
            return "one side's payee is \(match.1) (or an alias)"
        }
        if let match = clause.wholeMatch(of: /legs <= (\d+) days apart/), let days = Int(match.1) {
            return days == 0
                ? "both sides on the same day" : "sides within \(days) day\(days == 1 ? "" : "s")"
        }
        return clause
    }
}

/// How many pairs of transactions a transfer rule would link at once. The server links them only
/// when the same number comes back, so nobody confirms one number and gets another.
public struct LinkConfirmation: Hashable, Sendable {
    public let count: Int
    let activates: Bool

    /// The count in the server's refusal. Nil when it says something else, or two numbers that
    /// differ.
    static func count(in message: String) -> Int? {
        guard let said = message.firstMatch(of: /would link (\d+)/),
            let asked = message.firstMatch(of: /confirm_links=(\d+)/),
            said.1 == asked.1
        else { return nil }
        return Int(said.1)
    }

    private func pairs(_ more: String = "") -> String {
        "\(count) \(more)\(count == 1 ? "pair" : "pairs")"
    }

    /// Nil when it links nothing: then nobody is asked.
    public var question: String? {
        guard count > 0 else { return nil }
        if activates {
            return "Activating this rule links \(pairs()) now, as soon as you confirm (also any "
                + "your matching option would leave as cards). Linking transactions changes no "
                + "balance, so the balance check cannot catch a wrong one; unlink one from the rule's list."
        }
        return "This change links \(pairs("more ")) now, as soon as you confirm (also any your "
            + "matching option would leave as cards)."
    }

    /// The button that says yes.
    public var button: String { "Link \(pairs()) and \(activates ? "Activate" : "Save")" }
}
