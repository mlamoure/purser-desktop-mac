import AppKit
import PurserKit

/// What the rows of one list are written with. They share it, so that a change of it reaches every
/// row that was read without making one of them anew: a live change to any account brings one.
@MainActor
final class RegisterWriting {
    private(set) var context: RegisterContext
    /// Whether this person may change anything.
    private(set) var canWrite: Bool
    /// Counts the changes: words of an earlier one are made again when they are next drawn.
    private(set) var version = 0

    init(_ context: RegisterContext, canWrite: Bool) {
        self.context = context
        self.canWrite = canWrite
    }

    func change(to context: RegisterContext, canWrite: Bool) {
        self.context = context
        self.canWrite = canWrite
        version += 1
    }
}

/// A line of the register: a transaction, or one line of a split under it. Its words are made when
/// it is first drawn, because most rows of a page that is read are never looked at.
@MainActor
final class RegisterItem: Identifiable {
    /// The transaction's own, and for a split's line the line's place after it.
    nonisolated let id: String
    let row: RegisterTransaction
    /// Nil for the transaction itself.
    let line: RegisterSplitLine?
    private let writing: RegisterWriting
    var canWrite: Bool { writing.canWrite }
    var context: RegisterContext { writing.context }
    var writingVersion: Int { writing.version }

    private var madeWords: (version: Int, words: RegisterRowWords)?
    private var madeLines: (version: Int, lines: [RegisterItem]?)?

    var words: RegisterRowWords {
        if let madeWords, madeWords.version == writing.version { return madeWords.words }
        let words = RegisterRowWords(row, in: context)
        madeWords = (writing.version, words)
        return words
    }

    var lines: [RegisterItem]? {
        guard line == nil else { return nil }
        if let madeLines, madeLines.version == writing.version { return madeLines.lines }
        let lines = row.splitLines(context.names).enumerated().map { index, line in
            RegisterItem(row, line: line, at: index, writing)
        }
        madeLines = (writing.version, lines)
        return lines
    }

    init(
        _ row: RegisterTransaction, line: RegisterSplitLine? = nil, at index: Int = 0,
        _ writing: RegisterWriting
    ) {
        id = line == nil ? row.id : "\(row.id).\(index)"
        self.row = row
        self.line = line
        self.writing = writing
    }

    /// A row on its own.
    convenience init(_ row: RegisterTransaction, canWrite: Bool, in context: RegisterContext) {
        self.init(row, RegisterWriting(context, canWrite: canWrite))
    }

    /// Whether a click on the mark changes it.
    var canMark: Bool { canWrite && line == nil && words.mark?.toggled != nil }

    /// The row as VoiceOver reads it.
    var spoken: String {
        guard let line else { return words.spoken }
        let amount = context.values.spokenMoney(line.amount, currency: context.currency)
        return ["Split line", line.name, amount, line.isWaiting ? RegisterSplitLine.waiting : nil]
            .compactMap(\.self).joined(separator: ", ")
    }
}

/// The register's columns. Their names are the server's sort keys.
@MainActor enum RegisterColumns {
    private static func image(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }

    private static let marks: [ClearedMark.State: (NSImage?, NSColor)] = [
        .cleared: (image("checkmark"), .readableGreen),
        .pending: (image("circle.lefthalf.filled"), .readableOrange),
        .notCleared: (image("circle"), .secondaryLabelColor),
    ]
    private static let schedule = image("calendar")

    /// `showsBalances` and `showsMemos` are asked for each cell, because both change while the
    /// table is there.
    static func make(
        showsBalances: @escaping () -> Bool, showsMemos: @escaping () -> Bool,
        chip: @escaping (RegisterItem) -> NSView?,
        change: @escaping (RegisterItem) -> String? = { _ in nil },
        onMark: @escaping (RegisterItem) -> Void
    ) -> [TableColumn<RegisterItem>] {
        var mark = TableColumn<RegisterItem>("cleared", "Cleared", kind: .mark, sortable: true) {
            cleared($0)
        }
        mark.sortsUpFirst = true
        mark.onClick = onMark
        var category = TableColumn<RegisterItem>("category", "Category", sortable: true) {
            Self.category($0, chip: chip)
        }
        category.width = 170
        var payee = TableColumn<RegisterItem>("payee", "Payee", sortable: true) {
            Self.payee($0, showsMemos: showsMemos(), change: change($0))
        }
        payee.width = 260
        // The smallest window has room for the agent's column too, without scrolling to the side.
        payee.leastWidth = 50
        category.leastWidth = 40
        var date = TableColumn<RegisterItem>("date", "Date", kind: .date, sortable: true) { item in
            guard item.line == nil else { return CellContent() }
            return CellContent(
                item.context.values.day(item.row.date),
                color: .secondaryLabelColor,
                copyText: item.row.date.iso)
        }
        var amount = TableColumn<RegisterItem>(
            "amount", "Amount", kind: .amount, sortable: true, cell: Self.amount)
        var balance = TableColumn<RegisterItem>("balance", "Balance", kind: .amount) { item in
            guard item.line == nil, showsBalances(), let balance = item.words.balance
            else { return CellContent() }
            return CellContent(
                balance, color: .secondaryLabelColor, copyText: item.row.balance?.string)
        }
        // No wider than a date and a balance of seven figures need, so that the smallest window
        // has room for the payee and shows every column.
        date.width = 94
        amount.width = 96
        // Up to ten figures before the point; the payee keeps the rest.
        amount.fit = ColumnFit(most: 140, widest: widestAmounts)
        balance.width = 102
        return [mark, date, payee, category, amount, balance]
    }

    private static func cleared(_ item: RegisterItem) -> CellContent {
        guard item.line == nil, let mark = item.words.mark else { return CellContent() }
        let (image, color) = marks[mark.state] ?? (nil, .secondaryLabelColor)
        return CellContent(
            color: color, copyText: mark.state.words, image: image,
            help: item.canMark ? mark.help : mark.words)
    }

    private static func payee(
        _ item: RegisterItem, showsMemos: Bool, change: String?
    ) -> CellContent {
        if let line = item.line {
            return CellContent(secondary: line.isWaiting ? RegisterSplitLine.waiting : nil)
        }
        let words = item.words
        // First what changed: the end is what a narrow column cuts.
        let quiet = [change] + (showsMemos ? [words.secondLine] : []) + words.tags.map(\.label)
        let secondary = quiet.compactMap(\.self).joined(separator: " · ")
        var cell = CellContent(
            words.name, secondary: secondary.isEmpty ? nil : secondary,
            color: words.isVoided ? .secondaryLabelColor : nil,
            help: [change, details(words).nonempty].compactMap(\.self).joined(separator: "\n")
                .nonempty)
        if words.schedule != nil { cell.symbol = schedule }
        return cell
    }

    /// What the symbol and the quiet words mean.
    private static func details(_ words: RegisterRowWords) -> String {
        let schedule = words.schedule.map { ["\($0.title). \($0.why)"] } ?? []
        return
            (schedule + words.tags.map { $0.why.isEmpty ? $0.label : "\($0.label): \($0.why)" })
            .joined(separator: "\n")
    }

    private static func category(
        _ item: RegisterItem, chip: (RegisterItem) -> NSView?
    ) -> CellContent {
        if let line = item.line { return CellContent(line.name, color: .secondaryLabelColor) }
        let words = item.words
        return CellContent(
            words.category,
            color: words.isVoided || words.isUncategorized ? .secondaryLabelColor : nil,
            view: chip(item), help: words.categoryHelp)
    }

    /// The longest amount of each currency and sign, those of a split's lines too. Figures are all
    /// as wide as each other.
    private static func widestAmounts(_ items: [RegisterItem]) -> [String] {
        struct Kind: Hashable {
            let currency: String
            let isNegative: Bool
        }
        var longest: [Kind: (length: Int, amount: Money, values: Values)] = [:]
        for item in items {
            let own = [item.row.void?.amount ?? item.row.amount].compactMap(\.self)
            for amount in own + item.row.splitBrief.map(\.amount) {
                let kind = Kind(currency: item.context.currency, isNegative: amount.isNegative)
                let length = amount.string.prefix { $0 != "." }.count
                if length > longest[kind]?.length ?? 0 {
                    longest[kind] = (length, amount, item.context.values)
                }
            }
        }
        return longest.map { kind, found in
            found.values.money(found.amount, currency: kind.currency, sign: .always)
        }
    }

    /// What is voided counts for nothing, and Copy has no line to strike it with: it copies no
    /// amount, whether or not the row was posted before.
    private static func amount(_ item: RegisterItem) -> CellContent {
        let (values, currency) = (item.context.values, item.context.currency)
        if let line = item.line {
            return CellContent(
                values.money(line.amount, currency: currency), color: .secondaryLabelColor,
                copyText: item.words.isVoided ? "" : line.amount.string)
        }
        // What the void took out, struck: the row's own amount is zero.
        if let was = item.row.void?.amount {
            var cell = CellContent(
                values.money(was, currency: currency), color: .secondaryLabelColor,
                copyText: "", help: item.words.was)
            cell.isStruck = true
            return cell
        }
        let style = AmountStyle(sign: .automatic, colorsGains: true)
        var cell = CellContent(
            item.words.amount,
            color: item.words.isVoided
                ? .secondaryLabelColor : style.color(item.row.amount, currency, values),
            copyText: item.words.isVoided ? "" : item.row.amount?.string)
        // One that was still pending when it was voided keeps its amount.
        cell.isStruck = item.words.isVoided
        return cell
    }
}

extension String {
    fileprivate var nonempty: String? { isEmpty ? nil : self }
}
