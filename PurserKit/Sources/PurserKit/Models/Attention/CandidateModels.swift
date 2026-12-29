import Foundation
import Observation
import PurserAPI

/// A bank transaction to choose from, as its row shows.
public struct AttentionCandidate: Identifiable, Equatable, Sendable {
    public let id: String
    public let date: String
    public let text: String
    public let account: String
    public let amount: String
    /// `2 days later · differs by +$1.20`
    public let difference: String
}

/// Find Payment: the bank transactions that could be a planned row, and the chosen one beside it.
@MainActor @Observable public final class FindPaymentModel {
    public private(set) var candidates: [AttentionCandidate] = []
    public private(set) var isReading = true
    public private(set) var problem: String?
    public private(set) var summary = ""
    /// More dates to search.
    public private(set) var canSearchMore = false
    public var selection: String?

    public let name: String
    public let title: String
    public let action: String
    /// Whether the row moves money between two accounts, so that the account says something.
    public let isTransfer: Bool

    @ObservationIgnored private let bill: Bill
    @ObservationIgnored private let client: PurserClient
    @ObservationIgnored private let words: AttentionWords
    @ObservationIgnored private let accountName: String
    @ObservationIgnored private var expected: Components.Schemas.ExpectedOut?
    @ObservationIgnored private var found: Components.Schemas.CandidatesOut?
    @ObservationIgnored private var days: Int?

    init(bill: Bill, client: PurserClient, words: AttentionWords, accountName: String) {
        self.bill = bill
        self.client = client
        self.words = words
        self.accountName = accountName
        name = bill.name
        title =
            "\(AttentionWords.find(bill.flow, entry: bill.isEntry).replacing("…", with: "")): "
            + bill.name
        action = AttentionWords.link(bill.flow, entry: bill.isEntry)
        isTransfer = bill.flow == .transfer
    }

    public func read() async {
        isReading = true
        problem = nil
        let path = "/expected/\(bill.id)"
        let query = days.map { [("days", "\($0)")] } ?? []
        let read = await Result<Void, PurserError>.reading {
            if expected == nil {
                expected = try await client.get(
                    .get(path), as: Components.Schemas.ExpectedOut.self)
            }
            found = try await client.get(
                .get("\(path)/candidates", query: query),
                as: Components.Schemas.CandidatesOut.self)
        }
        switch read {
        case .success?: show()
        case .failure(let error)?:
            problem = "Could not load bank transactions. \(ErrorWords(error).sentence)"
        case nil: return
        }
        isReading = false
    }

    public func searchMore() async {
        guard let wider = found?.widerDays else { return }
        days = wider
        await read()
    }

    private func show() {
        guard let found else { return }
        let words = words
        candidates = found.rows.map { row in
            AttentionCandidate(
                id: row.transactionId, date: words.day(row.date),
                text: Self.text(row.description, row.payee), account: row.accountName,
                amount: words.money(row.amount),
                difference: "\(words.apart(row.daysApart)) · \(words.differs(row.amountDifference))"
            )
        }
        if !candidates.contains(where: { $0.id == selection }) {
            // Return links what is chosen, so only a payment of the same amount is chosen for them.
            selection =
                found.rows.first { Money($0.amountDifference)?.isZero ?? false }?.transactionId
        }
        canSearchMore = found.widerDays != nil
        summary = sentence(found)
    }

    private func sentence(_ found: Components.Schemas.CandidatesOut) -> String {
        let reach = words.reach(found.days, of: bill.row.date)
        if found.rows.isEmpty {
            let within =
                found.days == 0
                ? "dated \(words.day(bill.row.date))"
                : "within \(words.days(found.days)) of \(words.day(bill.row.date))"
            return "No bank transaction \(within) could be this one."
                + (found.widerDays == nil ? "" : " Search more dates to look further.")
        }
        var text =
            found.days == found.automaticDays
            ? "\(reach): the dates Purser checks on its own." : "\(reach)."
        if found.truncated {
            text += " More transactions fit than are listed: the closest are shown."
        }
        return text
    }

    private static func text(_ description: String?, _ payee: String?) -> String {
        [description, payee].compactMap(\.self).first { !$0.isEmpty } ?? Values.missing
    }

    private static func expected(of row: Components.Schemas.CandidateOut) -> String? {
        guard let amount = Money(row.amount), let difference = Money(row.amountDifference) else {
            return nil
        }
        return Money.sum([amount, difference.negated])?.string
    }

    /// The accounts of a planned transfer.
    private var accountNames: String? {
        let names = [expected?.accountName ?? accountName, expected?.counterpartyName]
            .compactMap(\.self).filter { !$0.isEmpty }
        return names.isEmpty ? nil : names.joined(separator: " and ")
    }

    /// The chosen transaction under the planned row.
    public var comparison: AttentionItem.Comparison? {
        guard let row = found?.rows.first(where: { $0.transactionId == selection }) else {
            return nil
        }
        // The bank can report either side of a transfer, and says how far it is from that same side.
        // So what was expected of it is worked out from the bank's amount, as the web does.
        let amount = Self.expected(of: row)
        let spoken: (String?) -> String = { [words] in
            words.values.spokenMoney($0.flatMap { Money($0) }, currency: words.currency)
        }
        let isNegative: (String?) -> Bool = { $0.flatMap { Money($0) }?.isNegative ?? false }
        let difference = "\(words.differs(row.amountDifference)) · \(words.apart(row.daysApart))"
        return .init(
            sides: [
                .init(
                    name: bill.isEntry ? "Your entry" : "Expected",
                    date: words.day(bill.row.date, beside: row.date),
                    text: [bill.name, isTransfer ? accountNames : nil].compactMap(\.self)
                        .joined(separator: " · "), amount: words.money(amount),
                    spokenAmount: spoken(amount), isNegative: isNegative(amount)),
                .init(
                    name: "Bank", date: words.day(row.date, beside: bill.row.date),
                    text: [
                        Self.text(row.description, row.payee), isTransfer ? row.accountName : nil,
                    ].compactMap(\.self).joined(separator: " · "), amount: words.money(row.amount),
                    spokenAmount: spoken(row.amount), isNegative: isNegative(row.amount)),
            ],
            difference: difference.prefix(1).uppercased() + difference.dropFirst(),
            isLarge: false)
    }

    /// Outside the dates Purser checks, so nothing links it but the person.
    public var note: String? {
        guard let row = found?.rows.first(where: { $0.transactionId == selection }),
            !row.inAutomaticWindow
        else { return nil }
        return "This date is outside what Purser checks on its own, so it stays unlinked until you "
            + "link it."
    }
}

/// Pick the Right One: the account's bank rows around the scheduled date, after Not This One.
@MainActor @Observable public final class PickMatchModel {
    public private(set) var candidates: [AttentionCandidate] = []
    public private(set) var isReading = true
    public private(set) var problem: String?
    public var selection: String?

    @ObservationIgnored private let draft: JSONValue
    @ObservationIgnored private let client: PurserClient
    @ObservationIgnored private let words: AttentionWords
    @ObservationIgnored private let accountName: String

    init(draft: JSONValue, client: PurserClient, words: AttentionWords, accountName: String) {
        self.draft = draft
        self.client = client
        self.words = words
        self.accountName = accountName
    }

    private struct Page: Decodable {
        struct Row: Decodable {
            let id: String
            let date: String
            let amount: String
            let payee: String?
            let description: String?
            let scheduleId: String?
            let securitiesTrade: Bool?
            let valueChange: Bool?
            let startingBalance: Bool?

            private enum CodingKeys: String, CodingKey {
                case id, date, amount, payee, description
                case scheduleId = "schedule_id"
                case securitiesTrade = "securities_trade"
                case valueChange = "value_change"
                case startingBalance = "starting_balance"
            }

            /// A plain bank row, which a scheduled one can be matched to.
            var isPlain: Bool {
                scheduleId == nil
                    && ![securitiesTrade, valueChange, startingBalance].contains(true)
            }
        }
        let items: [Row]
    }

    public func read() async {
        isReading = true
        problem = nil
        guard let around = draft.day("expected_date") else { return }
        let request = APIRequest.get(
            "/transactions",
            query: [
                ("account", draft.text("account") ?? ""), ("status", "posted"),
                ("status", "pending"), ("start", around.adding(days: -10).iso),
                ("end", around.adding(days: 10).iso), ("limit", "25"),
            ])
        switch await Result<Page, PurserError>.reading({
            try await client.get(request, as: Page.self)
        }) {
        case .success(let page)?:
            let rows = page.items.filter { $0.isPlain && $0.id != draft.text("posted_id") }
            candidates = rows.map { row in
                let pair = RowPair(
                    expectedAmount: draft.text("expected_amount") ?? "0",
                    expectedDate: around.iso, postedAmount: row.amount, postedDate: row.date)
                return AttentionCandidate(
                    id: row.id, date: words.day(row.date),
                    text: [row.description, row.payee].compactMap(\.self)
                        .first { !$0.isEmpty } ?? Values.missing, account: accountName,
                    amount: words.money(row.amount), difference: words.difference(pair).text)
            }
            let amount = draft.money("expected_amount")
            selection = rows.first { amount != nil && Money($0.amount) == amount }?.id
        case .failure(let error)?:
            problem = "Could not load the bank transactions. \(ErrorWords(error).sentence)"
        case nil: return
        }
        isReading = false
    }
}

extension AttentionModel {
    public func findModel(_ id: String) -> FindPaymentModel? {
        bill(id).map {
            FindPaymentModel(
                bill: $0, client: client, words: words(on: $0.row.accountId),
                accountName: $0.row.accountName ?? "")
        }
    }

    public func pickModel(_ id: String) -> PickMatchModel? {
        card(id).map {
            PickMatchModel(
                draft: $0.draft, client: client, words: words(on: $0.draft.text("account")),
                accountName: accountName(of: $0.draft))
        }
    }

    /// What Mark Paid opens with.
    public struct Payment: Sendable {
        public let title: String
        public let action: String
        public let note: String
        public let amountLabel: String
        /// Without its sign: the words say which way the money goes.
        public let amount: Money?
        public let currency: String
        public let date: LedgerDay?
    }

    public func payment(_ id: String) -> Payment? {
        guard let bill = bill(id) else { return nil }
        let account = bill.row.accountName
        let action = AttentionWords.settle(bill.flow).replacing("…", with: "")
        let amount = bill.row.amount.flatMap { Money($0) }
        let actual = "with the amount and date it actually had."
        let (note, label) =
            switch bill.flow {
            case .payment:
                (
                    "Records this payment\(account.map { " from \($0)" } ?? "") as paid, \(actual)",
                    "Amount paid:"
                )
            case .income:
                (
                    "Records this deposit\(account.map { " to \($0)" } ?? "") as received, "
                        + actual, "Amount received:"
                )
            case .transfer: ("Records this transfer on both accounts, \(actual)", "Amount moved:")
            }
        let feeds = bill.flow == .transfer ? "these accounts" : "this account"
        return Payment(
            title: "\(action): \(bill.name)", action: action,
            note: "\(note) No bank feeds \(feeds), so nothing will arrive to match it.",
            amountLabel: label, amount: amount.map { $0.isNegative ? $0.negated : $0 },
            currency: currency(on: bill.row.accountId),
            date: LedgerDay(bill.row.date))
    }

    /// The schedule of a planned row.
    public func schedule(of id: String) -> String? { bill(id)?.row.scheduleId }

    /// The form of a schedule and the categories to choose from, for Edit Schedule.
    public func scheduleForm(_ id: String, today: LedgerDay) async throws -> (
        form: ScheduleForm, categories: [ScheduleForm.Account]
    ) {
        async let schedule = client.get(.get("/schedules/\(id)"), as: Schedule.self)
        async let categories = client.get(.get("/categories"), as: [ScheduleForm.Account].self)
        return try await (
            ScheduleForm(accounts: accounts, existing: schedule, today: today), categories
        )
    }

    public func save(_ form: ScheduleForm) async throws {
        _ = try await client.write(form.request)
        refresh()
        if let id = form.existing?.id { reads.refresh("/schedules/\(id)") }
    }

    /// The server's id of an item's suggestion.
    public func suggestion(of id: String) -> String? { card(id)?.id }

    /// What the item's suggestion is of: `schedule`, `split`, `trade_rule`…
    public func kind(of id: String) -> String? { card(id)?.kind }

    public func currency(of id: String) -> String {
        currency(on: id.split(separator: ":").last.map(String.init))
    }

    /// Whether the item is of a scheduled transaction, which Go to Schedule leads to.
    public func linkedSchedule(_ id: String) -> String? {
        bill(id)?.row.scheduleId ?? card(id)?.draft.text("schedule_id")
    }

    /// The day the item is expected now, where Choose Date starts.
    public func expectedDay(_ id: String) -> LedgerDay? {
        bill(id).flatMap { LedgerDay($0.row.date) }
    }

    /// What Choose Date says: the change is of this one payment.
    public func dateNote(_ id: String) -> String? {
        bill(id).map {
            "Expected \(words().day($0.row.date)). Changes this payment only."
                + ($0.isRecurring ? " The rest of the series keeps its dates." : "")
        }
    }

    /// What Skip This Payment asks. The next date of the series is read for it.
    public func skipQuestion(_ id: String) async -> (
        question: String, detail: String, action: String
    )? {
        guard let bill = bill(id) else { return nil }
        let words = words(on: bill.row.accountId)
        let amount = bill.row.amount.map { words.money($0) }
        let what = [bill.name, amount].compactMap(\.self).joined(separator: ", ")
        let named = "\(what) expected \(words.day(bill.row.date))"
        guard bill.isRecurring else {
            return ("Cancel \(named)?", "It will not be expected again.", "Cancel Payment")
        }
        let read = try? await client.get(
            .get("/expected/\(bill.id)"), as: Components.Schemas.ExpectedOut.self)
        let next = read?.nextDate.map { "The next one is expected \(words.day($0))." } ?? ""
        return ("Skip \(named)?", next, "Skip Payment")
    }
}
