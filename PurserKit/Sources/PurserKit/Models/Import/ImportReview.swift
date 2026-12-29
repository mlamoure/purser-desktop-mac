import Foundation

/// What Review says about the counted request. The numbers are the server's, for exactly the
/// request that Import sends.
public struct ImportReview: Hashable, Sendable {
    public struct Figure: Hashable, Sendable, Identifiable {
        public let value: String
        public let label: String
        public var id: String { label }
    }

    public struct Line: Hashable, Sendable, Identifiable {
        public let text: String
        /// Already so, or done for the person; the others are to be known.
        public var isDone = false
        public var id: String { text }
    }

    /// To be read before the import, with one thing to do about it.
    public struct Notice: Hashable, Sendable, Identifiable {
        public enum Act: Hashable, Sendable {
            /// Import only what is older than this, for these accounts of the file.
            case cutOff(LedgerDay, accounts: [String])
            case go(ImportStep)
        }

        public let title: String
        public let text: String
        public let button: String
        public let act: Act
        public var id: String { title + text }
    }

    /// One account in the table of every number.
    public struct AccountLine: Hashable, Sendable, Identifiable {
        public let id: String
        public let name: String
        /// In the order of the table's columns.
        public let numbers: [String]
    }

    /// The rows Quicken or the register never marked cleared.
    public struct Uncleared: Hashable, Sendable {
        public let sentence: String
        public let newer: String?
        /// `Post the 12 dated before`
        public let checkbox: String
        public let after: String
    }

    public let title: String
    public let subtitle: String?
    public let figures: [Figure]
    public let notices: [Notice]
    public let lines: [Line]
    public let uncleared: Uncleared?
    public let accounts: [AccountLine]
    /// The name of the default button: it says how many.
    public let button: String

    init(
        _ preview: ImportPreview, request: ImportRequest, kind: ImportKind,
        startsWithRule: Bool, isStale: Bool, leftOut: [String], known: [ImportPurserAccount],
        values: Values
    ) {
        let writer = Writer(
            preview: preview, request: request, isQuicken: kind == .quicken, known: known,
            values: values)
        title = writer.title
        subtitle = writer.subtitle
        figures = kind == .quicken ? writer.figures : []
        notices = writer.overlaps + writer.differences
        let hasRule = request.uncleared != nil || startsWithRule
        uncleared = hasRule ? writer.uncleared(isStale: isStale) : nil
        lines = writer.lines(leftOut: leftOut, tellsUncleared: uncleared == nil)
        accounts = writer.accounts
        let new = preview.newTransactions
        let promoted = preview.total(\.promoted)
        button =
            new == 0 && promoted > 0
            ? "Post \(values.count(promoted, "Row"))"
            : "Import \(values.count(new, "Transaction"))"
    }

    /// Every row is in Purser already.
    static func nothingNew(_ preview: ImportPreview, _ values: Values) -> String {
        let held = preview.total(\.skippedDedup)
        let which =
            held == 1
            ? "Its one transaction is" : "All \(values.number(held)) transactions are"
        return "\(which) already in Purser. Importing it again would add nothing."
    }
}

private struct Writer {
    let preview: ImportPreview
    let request: ImportRequest
    let isQuicken: Bool
    let known: [ImportPurserAccount]
    let values: Values

    private func count(_ number: Int, _ one: String) -> String { values.count(number, one) }
    private func total(_ key: KeyPath<ImportCounts, Int>) -> Int { preview.total(key) }

    private func name(_ path: String) -> String {
        known.first { $0.path == path || $0.id == path }?.name ?? path
    }

    /// The accounts of the file that rows go into.
    private var receiving: [ImportAccount] {
        preview.registerAccounts.filter { $0.counts.toImport > 0 }
    }

    private var investments: [ImportInvestments.Account] {
        preview.investments?.accounts.filter { $0.plan != nil } ?? []
    }

    // MARK: At the top

    var title: String {
        if isQuicken { return "Here is what the import will do" }
        var title = count(preview.newTransactions, "new transaction")
        if let start = preview.dateRange.start, let end = preview.dateRange.end {
            title += " from \(values.day(start)) to \(values.day(end))"
        }
        if !receiving.isEmpty { title += " into \(count(receiving.count, "account"))" }
        return title
    }

    var subtitle: String? {
        let created = preview.categoriesCreated.count
        guard !isQuicken, created > 0 else { return nil }
        return "\(values.count(created, "new category", "new categories")) will be made."
    }

    var figures: [ImportReview.Figure] {
        let targets = request.targets.values.filter { $0 != .leaveOut }
        let created = preview.categoriesCreated.count
        let new = preview.newTransactions
        var figures = [
            ImportReview.Figure(
                value: values.number(new), label: new == 1 ? "new transaction" : "new transactions"),
            ImportReview.Figure(
                value: values.number(targets.count),
                label: (targets.count == 1 ? "account" : "accounts")
                    + " · \(values.number(targets.count(where: \.isCreate))) new"),
            ImportReview.Figure(
                value: values.number(created),
                label: created == 1 ? "new category" : "new categories"),
        ]
        if !investments.isEmpty {
            let held = investments.reduce(0) { $0 + $1.securities }
            figures.append(
                ImportReview.Figure(
                    value: values.number(investments.count),
                    label: "investment \(investments.count == 1 ? "account" : "accounts") · "
                        + values.count(held, "security", "securities")))
        }
        return figures
    }

    // MARK: Notices

    var overlaps: [ImportReview.Notice] {
        (preview.overlaps ?? []).map { overlap in
            let months = overlap.months.map { month in
                LedgerDay(month.month + "-01").map { values.month($0, short: true) } ?? month.month
            }
            return ImportReview.Notice(
                title: "Read this first: \(name(overlap.account.path)) may get some months twice",
                text: "It already holds \(count(overlap.heldRows, "row")) in "
                    + "\(count(months.count, "month")) this file adds "
                    + "\(values.number(overlap.rows)) to (\(months.joined(separator: ", "))). That "
                    + "is usually an earlier import of the same history in another shape. If so, "
                    + "those months will count twice. Leave those months to what is there, or go "
                    + "ahead if the rows are different.",
                button: "Import Only What Is Older Than \(values.day(overlap.cutoff))",
                act: .cutOff(overlap.cutoff, accounts: overlap.fileAccounts))
        }
    }

    var differences: [ImportReview.Notice] {
        preview.accounts.compactMap { account in
            guard let check = account.cutoffCheck, check.differs else { return nil }
            let currency =
                account.currency(request.target(of: account.name), known: known)
                ?? Values.unknownCurrency
            return ImportReview.Notice(
                title: "\(account.label): the file and Purser differ on the day before the feed",
                text: "With this cutoff, \(values.money(check.fileBalance, currency: currency)) in "
                    + "the file and \(values.money(check.ledgerBalance, currency: currency)) in "
                    + "Purser.",
                button: "Choose Another Cutoff", act: .go(.accounts))
        }
    }

    // MARK: Lines

    func lines(leftOut: [String], tellsUncleared: Bool) -> [ImportReview.Line] {
        var lines: [ImportReview.Line] = []
        func add(_ text: String, isDone: Bool = false) {
            lines.append(ImportReview.Line(text: text, isDone: isDone))
        }
        let created = createdAccounts
        if !created.isEmpty { add("New accounts: \(ImportWords.list(created, values)).") }
        if !leftOut.isEmpty { add(ImportWords.leftOut(leftOut, values)) }
        let existing = receiving.filter { $0.willCreate == nil }.map(existingName)
        if !existing.isEmpty {
            add("Into accounts you have: \(ImportWords.list(existing, values)).", isDone: true)
        }
        let flipped = receiving.filter { request.flipsSigns(of: $0.name) }
            .map { $0.isUnnamed ? "the file's rows" : $0.name }
        if !flipped.isEmpty {
            add(
                "The amounts of \(ImportWords.list(flipped, values)) are imported with their signs "
                    + "flipped.")
        }
        let promoted = total(\.promoted)
        if promoted > 0 {
            add(
                "\(count(promoted, "row")) an earlier import left expected "
                    + "\(promoted == 1 ? "posts" : "post") now, marked cleared in this file.",
                isDone: true)
        }
        let held = total(\.skippedDedup)
        if held > 0 {
            add(
                "\(count(held, "row")) already in Purser \(held == 1 ? "is" : "are") skipped.",
                isDone: true)
        }
        addTransfers(add)
        let cut = total(\.skippedCutoff)
        if cut > 0 {
            let isFeed = preview.accounts.contains { $0.cutoffCheck != nil }
            add(
                (isFeed
                    ? "Rows from a bank feed's start on are left to the feed"
                    : "Rows on or after an account's cutoff are not imported")
                    + " (\(count(cut, "row"))).")
        }
        let uncleared = total(\.uncleared)
        if tellsUncleared, uncleared > 0 {
            add(
                "\(count(uncleared, "row")) \(uncleared == 1 ? "lands" : "land") as expected until "
                    + "the bank posts \(uncleared == 1 ? "it" : "them").")
        }
        let reminders = total(\.skippedScheduled)
        let zero = total(\.skippedZeroAmount)
        let skipped = [
            reminders > 0 ? count(reminders, "Quicken reminder") : nil,
            zero > 0 ? count(zero, "zero-amount row") : nil,
        ].compactMap(\.self)
        if !skipped.isEmpty { add("Not imported: \(skipped.joined(separator: ", ")).") }
        if !investments.isEmpty {
            add(
                "Investments: what \(count(investments.count, "account")) held each day, the "
                    + "file's prices and the accounts' cash.")
        }
        return lines
    }

    private func addTransfers(_ add: (String, Bool) -> Void) {
        let both = total(\.transfers)
        let one = total(\.oneLegTransfers)
        let onlyOne =
            one == 1
            ? "goes to an account you left out and imports one-sided."
            : "go to accounts you left out and import one-sided."
        if both > 0 {
            add(
                "\(count(both, "transfer row")) between your accounts "
                    + "\(both == 1 ? "books" : "book") once, both sides linked."
                    + (one > 0 ? " \(values.number(one)) \(onlyOne)" : ""), true)
        } else if one > 0 {
            add("\(count(one, "transfer")) \(onlyOne)", false)
        }
    }

    /// Every account the import makes, also those the file names only in transfers.
    private var createdAccounts: [String] {
        let names =
            preview.accounts.compactMap(\.willCreate?.name)
            + (preview.investments?.accounts ?? []).compactMap(\.plan?.willCreate?.name)
        var seen: Set<String> = []
        return names.filter { seen.insert($0).inserted }
    }

    private func existingName(_ account: ImportAccount) -> String {
        if let found = account.foundCreated {
            let label = account.isUnnamed ? "the file's rows" : account.name
            return "\(name(found)) (made by an earlier import, for \(label))"
        }
        return account.mapped.map { name($0.path) } ?? account.label
    }

    func uncleared(isStale: Bool) -> ImportReview.Uncleared? {
        let newer = total(\.uncleared)
        let posted = total(\.oldUnclearedPosted)
        guard newer + posted > 0 else { return nil }
        let hasRule = request.uncleared != nil
        var tells: String?
        // While the numbers are of another request, they say nothing about this one.
        if !isStale, newer == 1 {
            tells =
                "The \(hasRule ? "newer one" : "row") lands as expected until your bank posts it."
        } else if !isStale, newer > 1 {
            tells =
                "The \(values.number(newer)) \(hasRule ? "newer ones" : "rows") land as expected "
                + "until your bank posts them."
        }
        let which = isStale ? "those" : "the \(values.number(posted))"
        return ImportReview.Uncleared(
            sentence: "\(count(newer + posted, "row")) \(isQuicken ? "Quicken" : "the file") never "
                + "marked cleared.",
            newer: tells, checkbox: "Post \(which) dated before",
            after: "as \(isQuicken ? "Quicken" : "the register") counts them")
    }

    var accounts: [ImportReview.AccountLine] {
        preview.accounts.filter {
            $0.counts.inFile > $0.counts.skippedUnmapped + $0.counts.skippedInvestment
        }.map { account in
            let counts = account.counts
            return ImportReview.AccountLine(
                id: account.name, name: account.label,
                numbers: [
                    counts.toImport, counts.skippedDedup, counts.skippedCutoff, counts.uncleared,
                ].map(values.number))
        }
    }
}

extension ImportWords {
    static func leftOut(_ names: [String], _ values: Values) -> String {
        "Investment accounts left out: \(list(names, values)). Only an admin can import holdings: "
            + "ask an admin to import them."
    }
}
