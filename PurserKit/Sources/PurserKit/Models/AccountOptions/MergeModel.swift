import Foundation
import Observation
import PurserAPI

/// Match Split Entries: the split entries that wait on an account and the bank rows they may be.
/// The person ticks both sides; the server previews the merge as soon as they agree.
@MainActor @Observable public final class MergeModel {
    public struct Entry: Hashable, Sendable, Identifiable {
        public let transaction: String
        public let line: Int
        public let date: LedgerDay?
        public let name: String
        public let amount: Money
        /// "waiting 10 days", and that no bank row fits it.
        public let note: String
        public var id: String { Self.id(transaction, line) }

        static func id(_ transaction: String, _ line: Int) -> String { "\(transaction):\(line)" }
    }

    public struct Row: Hashable, Sendable, Identifiable {
        public let id: String
        public let date: LedgerDay?
        public let name: String
        public let amount: Money
        public let status: String
    }

    struct Selection: Hashable, Sendable {
        var entries: [Entry]
        var rows: [Row]

        /// One entry and one row are a link, for which there can be a rule.
        var isPair: Bool { entries.count == 1 && rows.count == 1 }
        var isReady: Bool { !entries.isEmpty && !rows.isEmpty }
        var entriesTotal: Money? { .sum(entries.map(\.amount)) }
        var rowsTotal: Money? { .sum(rows.map(\.amount)) }
        var difference: Money? {
            guard let rowsTotal, let entriesTotal else { return nil }
            return .sum([rowsTotal, entriesTotal.negated])
        }
        var agrees: Bool { isReady && difference?.isZero == true }

        func body(account: String, options: LinkOptions?, dryRun: Bool) -> JSONValue {
            var body: [String: JSONValue] = [
                "account": .string(account),
                "entries": .array(
                    entries.map {
                        [
                            "transaction_id": .string($0.transaction),
                            "line": .number(Decimal($0.line)),
                        ]
                    }),
                "row_ids": .array(rows.map { .string($0.id) }), "dry_run": .bool(dryRun),
            ]
            // A set of rows is never matched by a rule.
            if isPair, !dryRun, let options, options.makesRule {
                body["create_rule"] = true
                if options.linksEarlier {
                    body["link_earlier"] = true
                    body["confirm_links"] = .number(Decimal(options.earlierCount))
                }
            }
            return .object(body)
        }
    }

    /// What the server says a merge does, or did.
    public struct Answer: Decodable, Hashable, Sendable {
        struct Part: Decodable, Hashable, Sendable {}
        let date: LedgerDay?
        let amount: Money
        let entries: [Part]
        let rows: [Part]
    }

    public static let title = "Match Split Entries"
    public static let lead =
        "Tick the split entries and the bank transactions that match them; both sides add up to the "
        + "same amount. The bank transactions become the record on this account, on the bank's "
        + "dates, and list the entries they cover. You can undo the match later."
    public static let nothing =
        "No split entry is waiting for a bank transaction on this account."

    public let account: AccountSettings
    public private(set) var isReading = true
    /// Why the entries did not load.
    public private(set) var problem: String?
    public private(set) var entries: [Entry] = []
    public private(set) var rows: [Row] = []
    private var tickedEntries: Set<String>
    private var tickedRows: Set<String>
    private var preview: (selection: Selection, answer: Answer)?
    /// Why the server would not merge what is ticked.
    private var refusal: (selection: Selection, words: String)?
    /// The rule for the next ones, for one entry and one row.
    public private(set) var link: LinkModel?

    @ObservationIgnored private let writer: AccountWriter
    @ObservationIgnored private let values: Values
    @ObservationIgnored private var asking: Task<Void, Never>?

    /// `row` and `entries` are ticked at first: a combination that Needs Attention found.
    public init(
        _ account: AccountSettings, writer: AccountWriter, values: Values, row: String? = nil,
        entries: [(transaction: String, line: Int)] = []
    ) {
        self.account = account
        self.writer = writer
        self.values = values
        tickedRows = row.map { [$0] } ?? []
        tickedEntries = Set(entries.map { Entry.id($0.transaction, $0.line) })
    }

    public var isEmpty: Bool { !isReading && problem == nil && entries.isEmpty && rows.isEmpty }

    // MARK: Reading

    public func read() async {
        isReading = true
        problem = nil
        let request = OlderSplitEntries.request(account: account.id)
        let answer = await Result<[Components.Schemas.SplitEntriesOut], PurserError>.reading {
            try await writer.client.get(
                request, as: [Components.Schemas.SplitEntriesOut].self)
        }
        guard let answer else { return }
        isReading = false
        switch answer {
        case .success(let groups): take(groups.first { $0.accountId == account.id })
        case .failure(let error):
            problem = "Could not load the split entries: \(ErrorWords(error).sentence)"
        }
    }

    private func take(_ group: Components.Schemas.SplitEntriesOut?) {
        entries = (group?.entries ?? []).compactMap { entry in
            guard let amount = Money(entry.amount) else { return nil }
            let days = values.count(entry.waitingDays, "day", "days")
            return Entry(
                transaction: entry.transactionId, line: entry.line,
                date: entry.date.flatMap(LedgerDay.init),
                name: entry.payee?.nonblank ?? entry.memo?.nonblank ?? "Split", amount: amount,
                note: "waiting \(days)" + (entry.noCounterpart ? " · no bank transaction fits" : "")
            )
        }
        rows = (group?.rows ?? []).compactMap { row in
            guard let amount = Money(row.amount) else { return nil }
            return Row(
                id: row.transactionId, date: LedgerDay(row.date),
                name: row.description?.nonblank ?? "Bank transaction", amount: amount,
                status: values.choice(.transactionStatus, row.status))
        }
        tickedEntries.formIntersection(entries.map(\.id))
        tickedRows.formIntersection(rows.map(\.id))
        changed()
    }

    // MARK: Ticks

    var selection: Selection {
        Selection(
            entries: entries.filter { tickedEntries.contains($0.id) },
            rows: rows.filter { tickedRows.contains($0.id) })
    }

    public func isTicked(entry id: String) -> Bool { tickedEntries.contains(id) }
    public func isTicked(row id: String) -> Bool { tickedRows.contains(id) }

    public func tick(entries ids: [String], _ isTicked: Bool) {
        if isTicked { tickedEntries.formUnion(ids) } else { tickedEntries.subtract(ids) }
        changed()
    }

    public func tick(rows ids: [String], _ isTicked: Bool) {
        if isTicked { tickedRows.formUnion(ids) } else { tickedRows.subtract(ids) }
        changed()
    }

    private func changed() {
        asking?.cancel()
        let selection = selection
        link = nil
        // The same ticks made again are a new question: the last answer may have been a lost line.
        preview = nil
        refusal = nil
        // Sides that differ are refused, so the server is asked only once they agree.
        guard selection.agrees else { return }
        if selection.isPair {
            let link = LinkModel(
                ids: [selection.entries[0].transaction, selection.rows[0].id],
                client: writer.client,
                words: AttentionWords(values: values, currency: account.currency))
            self.link = link
            Task { await link.read() }
        }
        asking = Task { [weak self, writer] in
            let answer = await Result<Answer, PurserError>.reading {
                try await writer.merge(selection, options: nil, dryRun: true)
            }
            guard !Task.isCancelled, let self, let answer else { return }
            switch answer {
            case .success(let answer): preview = (selection, answer)
            case .failure(let error): refusal = (selection, ErrorWords(error).sentence)
            }
        }
    }

    // MARK: Words

    /// `Split entries $300.00 · Bank transactions $300.00 · Difference $0.00 · The two sides agree.`
    public var totals: String {
        func money(_ money: Money?) -> String {
            values.nonzeroMoney(money, currency: account.currency)
        }
        let selection = selection
        var parts = [
            "Split entries \(money(selection.entriesTotal))",
            "Bank transactions \(money(selection.rowsTotal))",
        ]
        if !selection.entries.isEmpty || !selection.rows.isEmpty {
            parts.append("Difference \(money(selection.difference))")
        }
        if selection.agrees { parts.append("The two sides agree.") }
        return parts.joined(separator: " · ")
    }

    /// The preview of exactly what is ticked. A preview of anything else does not stand.
    public var previewWords: String? {
        guard let preview, preview.selection == selection else { return nil }
        let answer = preview.answer
        let rows =
            answer.rows.count == 1
            ? "the bank transaction" : "the \(answer.rows.count) bank transactions"
        let day = answer.date.map { ", \(values.day($0))" } ?? ""
        let entries = values.count(answer.entries.count, "split entry", "split entries")
        return "Matching makes \(rows) the record on this account\(day), "
            + "\(values.money(answer.amount, currency: account.currency)), covering \(entries). "
            + "The entries leave this register and are listed on the record."
    }

    public var refusalWords: String? {
        refusal.flatMap { $0.selection == selection ? $0.words : nil }
    }

    public var canMerge: Bool { previewWords != nil && link?.isChecking != true }

    // MARK: Merging

    /// Leaves an entry as recorded, and reads the rest again.
    public func keep(_ id: String) async throws {
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        try await writer.keep(entry)
        await read()
    }

    /// What was on screen when the button was pressed.
    public struct Confirmed: Sendable {
        let selection: Selection
        let options: LinkOptions?
    }

    public func confirm() throws -> Confirmed {
        guard canMerge, let selection = preview?.selection else { throw CancellationError() }
        return Confirmed(selection: selection, options: link?.options)
    }

    public func merge(_ confirmed: Confirmed) async throws {
        _ = try await writer.merge(confirmed.selection, options: confirmed.options, dryRun: false)
    }
}
