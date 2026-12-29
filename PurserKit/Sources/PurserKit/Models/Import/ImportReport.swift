import Foundation

/// What Result says.
public struct ImportReport: Hashable, Sendable {
    /// An account that does not agree with Quicken, or that stays open.
    public struct Check: Hashable, Sendable, Identifiable {
        public let name: String
        public let place: String
        public let file: String
        public let purser: String
        public let difference: String
        /// Why it stays open, in place of the figures.
        public let reason: String?
        /// Its register.
        public let account: String?
        public var id: String { name + place }
    }

    /// Something to do next.
    public struct Next: Hashable, Sendable, Identifiable {
        public enum Place: Hashable, Sendable {
            case attention, connections, investments
        }

        public let title: String
        public let detail: String
        public let place: Place
        public var id: String { title }
    }

    public let title: String
    public let summary: String
    public let checked: String?
    public let checks: [Check]
    public let next: [Next]
    public let accounts: [ImportReview.AccountLine]

    init(
        _ result: ImportResult, leftOut: [String], known: [ImportPurserAccount],
        currencies: Currencies, values: Values
    ) {
        let new = result.newTransactions
        title =
            new == 0 && result.promoted > 0
            ? "Posted \(values.count(result.promoted, "transaction")) already in Purser"
            : "Imported \(values.count(new, "new transaction"))"
        summary = Self.summary(result, leftOut: leftOut, values)
        let differing = (result.reconciliation ?? []).filter { $0.status == "differs" }
        let leftOpen = result.leftOpen ?? []
        checked = Self.checked(result, differs: differing.count, leftOpen: leftOpen.count, values)
        checks =
            differing.map { account in
                let first = account.firstDifference
                let currency =
                    known.first { $0.id == account.account?.id }?.currency
                    ?? currencies[account.fileAccount] ?? Values.unknownCurrency
                func money(_ value: Money??) -> String {
                    values.money(value ?? nil, currency: currency)
                }
                return Check(
                    name: account.fileAccount, place: values.day(first?.asOf),
                    file: money(first?.fileBalance), purser: money(first?.ledgerBalance),
                    difference: money(first?.difference), reason: nil, account: account.account?.id)
            }
            + leftOpen.map { account in
                let currency = currencies[account.fileAccount] ?? Values.unknownCurrency
                let why =
                    account.reason == "balance"
                    ? "it holds \(values.money(account.balance, currency: currency))"
                    : account.detail ?? account.reason
                return Check(
                    name: account.fileAccount, place: "Closed in Quicken", file: "", purser: "",
                    difference: "", reason: "Left open: \(why)", account: nil)
            }
        next = Self.next(result, known: known, values)
        accounts = result.perAccount.sorted { $0.key < $1.key }.map { name, counts in
            ImportReview.AccountLine(
                id: name, name: name == ImportAccount.unnamed ? "The file's rows" : name,
                numbers: [
                    counts.wouldImport, counts.transfers, counts.oneLegTransfers, counts.uncleared,
                    counts.skippedDedup, counts.skippedCutoff,
                ].map(values.number))
        }
    }

    private static func summary(
        _ result: ImportResult, leftOut: [String], _ values: Values
    ) -> String {
        var sentences: [String] = []
        let accounts = result.accountsCreated.count
        let categories = result.categoriesCreated.count
        let made = [
            accounts > 0 ? values.count(accounts, "account") : nil,
            categories > 0 ? values.count(categories, "category", "categories") : nil,
        ].compactMap(\.self)
        if !made.isEmpty {
            let was = accounts + categories == 1 ? "was" : "were"
            sentences.append("\(made.joined(separator: " and ")) \(was) created.")
        }
        if let closed = result.closed?.count, closed > 0 {
            sentences.append(
                "\(values.count(closed, "account")) closed in Quicken "
                    + "\(closed == 1 ? "is" : "are") closed here too.")
        }
        if result.promoted > 0, result.newTransactions > 0 {
            sentences.append(
                "\(values.count(result.promoted, "transaction")) already in Purser "
                    + "\(result.promoted == 1 ? "was" : "were") posted.")
        }
        if !leftOut.isEmpty { sentences.append(ImportWords.leftOut(leftOut, values)) }
        return sentences.joined(separator: " ")
    }

    private static func checked(
        _ result: ImportResult, differs: Int, leftOpen: Int, _ values: Values
    ) -> String? {
        guard let all = result.reconciliation, !all.isEmpty else { return nil }
        let matching = all.count { $0.status == "matches" || $0.status == "explained" }
        var text =
            "\(values.count(matching, "account")) \(matching == 1 ? "matches" : "match") Quicken's "
            + "balance at every year end."
        let others = [
            differs > 0 ? "\(values.number(differs)) \(differs == 1 ? "differs" : "differ")" : nil,
            leftOpen > 0
                ? "\(values.number(leftOpen)) \(leftOpen == 1 ? "stays" : "stay") open" : nil,
        ].compactMap(\.self)
        if !others.isEmpty { text += " \(others.joined(separator: ", and "))." }
        return text
    }

    private static func next(
        _ result: ImportResult, known: [ImportPurserAccount], _ values: Values
    ) -> [Next] {
        var next: [Next] = []
        if result.uncategorized > 0 {
            next.append(
                Next(
                    title: "Categorize \(values.count(result.uncategorized, "transaction")) that "
                        + "came without a category",
                    detail: "Needs attention groups them by payee, and your agent can do it in "
                        + "one pass", place: .attention))
        }
        let unpaired = result.transfersUnpaired.count
        if unpaired > 0 {
            next.append(
                Next(
                    title: "Pair \(values.count(unpaired, "one-sided transfer"))",
                    detail: "a likely match is listed for each", place: .attention))
        }
        let created = Set(result.accountsCreated)
        let unfed = known.count { created.contains($0.path) && !$0.hasFeed && !$0.isVirtual }
        if unfed > 0 {
            next.append(
                Next(
                    title: "Connect your bank feed for new activity",
                    detail: "\(values.count(unfed, "new account")) "
                        + "\(unfed == 1 ? "has" : "have") none yet", place: .connections))
        }
        if result.investments != nil {
            next.append(
                Next(
                    title: "Look at Investments",
                    detail: "check the holdings and any split Quicken downloaded",
                    place: .investments))
        }
        return next
    }
}
