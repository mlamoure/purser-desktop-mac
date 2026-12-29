import Foundation

/// A line of the Bills & income outline: an account, its schedules, and each one's occurrences.
public struct BillsRow: Identifiable, Sendable {
    public enum Kind: Sendable {
        case account(ScheduleGroup)
        case schedule(ScheduleRow)
        /// An occurrence that is still to come, or that has entered.
        case occurrence(Occurrence, of: ScheduleRow)
        /// The heading above the matched occurrences.
        case matched(ScheduleRow)
        case past(Occurrence, of: ScheduleRow)
        /// Why there is no occurrence to show.
        case note(ScheduleRow)
    }

    /// What the line says, column by column.
    public struct Cells: Hashable, Sendable {
        public var name: String
        public var detail: String?
        public var category = ""
        public var repeats = ""
        public var amount = ""
        public var nextDue = ""
        public var status = ""
        /// Where the amount comes from.
        public var amountHelp: String?
    }

    /// One for each line of the table: a schedule is in the list of both a transfer's accounts.
    public let id: String
    public let kind: Kind
    public let cells: Cells
    /// The sentence VoiceOver reads.
    public let spoken: String
    /// The amount shown, for its colour and for copying.
    public let money: Money?
    public let isEstimated: Bool
    public let children: [BillsRow]?

    public var schedule: ScheduleRow? {
        switch kind {
        case .account: nil
        case .schedule(let row), .matched(let row), .note(let row): row
        case .occurrence(_, let row), .past(_, let row): row
        }
    }

    public var occurrence: Occurrence? {
        switch kind {
        case .occurrence(let occurrence, _), .past(let occurrence, _): occurrence
        default: nil
        }
    }

    /// What a notice of a change calls it: the schedule's or the occurrence's own id.
    var changes: String? {
        switch kind {
        case .schedule(let row): row.schedule.id
        case .occurrence(let occurrence, _): occurrence.id
        default: nil
        }
    }

    /// The account whose list the line is in.
    public var accountID: String {
        if case .account(let group) = kind { return group.id }
        return schedule?.account.id ?? ""
    }
}

/// What is known of a schedule's occurrences.
public enum KnownOccurrences: Sendable {
    case loading
    case known(ScheduleOccurrences)
    case failed(PurserError)
}

/// Makes the lines.
struct BillsRows {
    let names: PathNames
    let values: Values
    let occurrences: [Schedule.ID: KnownOccurrences]

    func account(_ group: ScheduleGroup) -> BillsRow {
        let summary = values.summary(group)
        // In the columns that say the same of a schedule, where they have room.
        return BillsRow(
            id: group.id, kind: .account(group),
            cells: .init(
                name: group.account.name, category: values.scheduled(group.rows.count),
                nextDue: group.nextDue.map { values.day($0) } ?? ""),
            spoken: "\(group.account.name), \(summary)", money: nil, isEstimated: false,
            children: group.rows.map(schedule))
    }

    func schedule(_ row: ScheduleRow) -> BillsRow {
        let words = ScheduleWords(row, names: names, values: values)
        return BillsRow(
            id: row.id, kind: .schedule(row),
            cells: .init(
                name: words.name, category: words.category, repeats: words.repeats,
                amount: words.amount, nextDue: words.nextDue, status: words.status,
                amountHelp: words.amountSource),
            spoken: words.spoken, money: row.amount, isEstimated: words.isEstimated,
            children: children(row))
    }

    private func children(_ row: ScheduleRow) -> [BillsRow] {
        switch occurrences[row.schedule.id] ?? .loading {
        case .loading: return [note("Loading…", row)]
        case .failed(let error): return [note(ErrorWords(error).sentence, row)]
        case .known(let found):
            if found.live.isEmpty, found.matched.isEmpty {
                return [note("No live instances.", row)]
            }
            let live = found.live.map { occurrence($0, of: row) }
            return found.matched.isEmpty ? live : live + [matched(found.matched, row)]
        }
    }

    private func matched(_ found: [Occurrence], _ row: ScheduleRow) -> BillsRow {
        let count = found.count.formatted(IntegerFormatStyle(locale: values.locale))
        let name = "Recently matched occurrences"
        let limit = "\(count), up to 50"
        return BillsRow(
            id: "\(row.id):matched", kind: .matched(row),
            cells: .init(name: name, category: limit), spoken: "\(name), \(limit)", money: nil,
            isEstimated: false,
            children: found.map { self.row($0, .past($0, of: row), row) })
    }

    func occurrence(_ occurrence: Occurrence, of row: ScheduleRow) -> BillsRow {
        self.row(occurrence, .occurrence(occurrence, of: row), row)
    }

    private func row(_ occurrence: Occurrence, _ kind: BillsRow.Kind, _ row: ScheduleRow)
        -> BillsRow
    {
        let words = OccurrenceWords(
            occurrence, currency: row.schedule.currency, isOtherSide: row.isOtherSide,
            values: values)
        return BillsRow(
            id: "\(row.id):\(occurrence.id)", kind: kind,
            cells: .init(
                name: words.date, detail: words.slot, category: words.basis ?? "",
                repeats: words.certainty ?? "", amount: words.amount, status: words.state ?? "",
                amountHelp: words.basisDetail),
            spoken: words.spoken,
            money: row.isOtherSide ? occurrence.amount?.negated : occurrence.amount,
            isEstimated: words.isEstimated, children: nil)
    }

    private func note(_ words: String, _ row: ScheduleRow) -> BillsRow {
        BillsRow(
            id: "\(row.id):note", kind: .note(row), cells: .init(name: words), spoken: words,
            money: nil, isEstimated: false, children: nil)
    }
}
