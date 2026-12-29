import Foundation
import Observation
import PurserAPI

/// Changes an account's rows. Every write goes out as one of `RegisterWrites`, once: a second call
/// for a row whose first is still on its way does nothing.
@MainActor @Observable public final class RegisterEditor {
    /// What the server proposes to match, by the bank row's id.
    private var matches: [String: RecommendedMatch] = [:]
    /// Pairs that a new row's save answered, until the row has a card of its own.
    private var pairs: [String: TransferPair] = [:]
    /// An AI model is set up on the server.
    public private(set) var hasModel = false

    /// The rows' recommendations changed.
    @ObservationIgnored public var onRecommendations: (() -> Void)?

    @ObservationIgnored let client: PurserClient
    @ObservationIgnored private let reads: Reads
    /// The account whose rows it changes.
    @ObservationIgnored public let account: String
    /// Nil once its window has closed: a change that is on its way then ends without it.
    @ObservationIgnored private(set) weak var page: (any EditedRegister)?
    @ObservationIgnored private var watches: [Watch] = []
    @ObservationIgnored private var running: Set<String> = []

    init(page: any EditedRegister, client: PurserClient, reads: Reads) {
        self.page = page
        account = page.id
        self.client = client
        self.reads = reads
    }

    func start() {
        struct Status: Decodable { let configured: Bool }
        guard watches.isEmpty else { return }
        watches = [
            reads.watch(.get("/matching/proposed"), as: [RecommendedMatch].self) { [weak self] in
                guard let self, let found = try? $0.get() else { return }
                matches = Dictionary(
                    found.map { ($0.postedID, $0) }, uniquingKeysWith: { first, _ in first })
                onRecommendations?()
            },
            reads.watch(.get("/categorize/status"), as: Status.self) { [weak self] in
                if let status = try? $0.get() { self?.hasModel = status.configured }
            },
        ]
    }

    func pause() { for watch in watches { watch.pause() } }
    func resume() { for watch in watches { watch.resume() } }

    // MARK: What is offered

    public var canWrite: Bool { page?.canWrite == true }
    public var currency: String { page?.edited?.currency ?? "USD" }
    /// A closed account takes no new transactions.
    public var canAdd: Bool {
        canWrite && page?.context != nil && page?.edited?.isClosed == false && page?.today != nil
    }

    public func offers(_ row: RegisterTransaction) -> RowOffers {
        RowOffers(row, canWrite: canWrite)
    }

    /// The most certain first.
    public func recommendations(_ row: RegisterTransaction) -> [Recommendation] {
        guard row.void == nil else { return [] }
        return [
            matches[row.id].map(Recommendation.match),
            (row.recommendedTransfer ?? pairs[row.id]).map(Recommendation.transfer),
            row.recommendedSplit.map(Recommendation.split),
        ].compactMap(\.self)
    }

    /// The categories of a row's field, and the accounts it can move money to.
    public func categories(
        for row: RegisterTransaction? = nil, moneyIn: Bool, includesClosed: Bool = false,
        ownAccount: String? = nil
    ) -> CategoryList {
        let holdsFeed = page?.edited?.takesHoldingsFromFeed == true
        return CategoryList(
            categories: page?.categories ?? [], accounts: page?.accounts ?? [],
            account: ownAccount ?? page?.edited?.path,
            offer: .init(
                moneyIn: moneyIn, transfers: true,
                securitiesTrade: row.map { $0.securitiesTrade || holdsFeed && !$0.isTransfer }
                    ?? false, closedAccounts: includesClosed))
    }

    public func payees(of row: RegisterTransaction? = nil) -> PayeeCompletion {
        PayeeCompletion(account: row?.splitAccountPath ?? page?.edited?.path, client: client)
    }

    // MARK: Writing

    /// Runs a change of a row, alone, and reads what it touched again. The page's own changes do
    /// not glow.
    /// `name` is for a change that others of the row need not wait for.
    private func change<T>(
        _ id: String, as name: String? = nil, _ work: () async throws -> T
    ) async throws -> T {
        let name = name ?? id
        guard running.insert(name).inserted else { throw CancellationError() }
        page?.touched(id)
        defer {
            running.remove(name)
            page?.touched(id)
            reads.refresh(
                "/transactions", "/transactions/selection", "/accounts", "/accounts/\(account)",
                "/matching/proposed",
                "/transactions/\(id)", "/transactions/\(id)/history")
        }
        return try await work()
    }

    @discardableResult func send(_ id: String, _ request: APIRequest) async throws
        -> APIAnswer
    { try await change(id) { try await client.write(request) } }

    /// Changes a row only while it is what the person saw. A bank row that matched it meanwhile
    /// answers to the same id, and would be the one that is changed.
    @discardableResult private func send(
        _ row: RegisterTransaction, _ request: APIRequest, own: RowState? = nil
    ) async throws -> APIAnswer {
        try await change(row.id) {
            try await checkIsUnchanged(row, own)
            return try await client.write(request)
        }
    }

    /// `own` is what an earlier part of the same edit made of the row.
    private func checkIsUnchanged(_ row: RegisterTransaction, _ own: RowState?) async throws {
        let now: RowState
        do {
            now = try await client.get(
                RegisterPlace.row(row.id, account: account), as: RowState.self)
        } catch PurserError.refused(status: 404, _, _, _, _) { throw StaleEdit(nil) }
        // No edit in place posts a row: the bank's row came just before that part.
        guard now.id == row.id, now.status == own?.status ?? row.status, own?.status != "posted"
        else { throw StaleEdit(now, hasSaved: own != nil) }
    }

    /// Read before the first call of a change: later its page may be gone.
    private var accountPath: String {
        get throws {
            guard let path = page?.edited?.path else { throw CancellationError() }
            return path
        }
    }

    func fed(_ path: String) -> FedAccount? {
        page?.accounts?.first { $0.path == path }.map { FedAccount($0) }
    }

    // MARK: A new row

    private func new(_ fields: RowFields) -> NewRow? {
        guard let account = page?.edited, let today = page?.today else { return nil }
        return NewRow(
            account: account.fed, fields: fields, other: fields.transferTarget.flatMap(fed),
            today: today)
    }

    /// What will become of the row as it is typed.
    public func hint(_ fields: RowFields) -> String? {
        guard let new = new(fields) else { return nil }
        let isTransfer = fields.transferTarget != nil
        if isTransfer, new.other == nil { return nil }
        return new.mode.hint(isTransfer: isTransfer)
    }

    /// What a row says once it is saved, when it waits for its bank's.
    func saved(_ fields: RowFields, hidesPlans: Bool) -> EditNotice? {
        new(fields)?.saved(isHidden: hidesPlans).map { EditNotice($0) }
    }

    /// Saves a new row and returns its id.
    public func add(_ fields: RowFields) async throws -> String {
        guard let new = new(fields), let page, let account = page.edited else {
            throw CancellationError()
        }
        let request = try new.request(page.sessionValues)
        let saved = try await change("new") {
            try await client.write(request).decode(SavedTransaction.self)
        }
        self.page?.touched(saved.id)
        for pair in saved.pairs(account: account.name) where pairs[saved.id] == nil {
            pairs[saved.id] = pair
        }
        return saved.id
    }

    // MARK: Fields

    /// What a save came to.
    public enum Saved: Sendable {
        /// `notice` says what the row does not show, `change` what a posted row was before.
        case done(notice: String?, change: EditNotice? = nil)
        /// Nothing is saved until the person agrees.
        case review(PostedReview)
        /// The account has rows of the same amount the other way round: one could be linked.
        case partners(TransferPartners, target: String)
    }

    /// Saves what was changed, and nothing else. `edit` keeps what is saved already, so that a
    /// save that failed half way goes on where it stopped.
    func save(_ row: RegisterTransaction, _ edit: inout RowEdit, asksPartners: Bool) async throws
        -> Saved
    {
        let offers = offers(row)
        let account = try accountPath
        guard let values = page?.sessionValues else { throw CancellationError() }
        try edit.check(values)
        if offers.edit == .reviewed,
            edit.changesLedger
                || edit.changesCategory && row.isTransfer && row.hasLinkedOriginals
        {
            guard
                let body = try edit.correction(
                    account: row.splitAccountPath ?? account, values)
            else { return .done(notice: nil) }
            return .review(
                try await preview(
                    row.id, body, memo: edit.changesMemo ? edit.fields.memo : nil))
        }
        if offers.edit == .reviewed, edit.changesMemo {
            try await send(row.id, RegisterWrites.memo(row.id, edit.fields.memo))
            edit.savedFields()
        } else if offers.edit == .inPlace, let changes = try edit.changes(account: account, values)
        {
            let answer = try await send(
                row, RegisterWrites.update(row.id, changes), own: edit.own)
            edit.savedFields()
            edit.own = (try? answer.decode(RowState.self)) ?? edit.own
        }
        guard edit.changesCategory else { return .done(notice: nil) }
        let saved = try await setCategory(
            row, edit.fields.category, on: account, asksPartners: asksPartners, own: edit.own)
        if case .done = saved { edit.savedCategory() }
        return saved
    }

    /// Gives a row another category, or makes it a transfer.
    public func setCategory(
        _ row: RegisterTransaction, _ value: String, asksPartners: Bool = true
    ) async throws -> Saved {
        try await setCategory(row, value, on: accountPath, asksPartners: asksPartners, own: nil)
    }

    /// `own` is what an earlier part of the same edit made of the row.
    private func setCategory(
        _ row: RegisterTransaction, _ value: String, on account: String, asksPartners: Bool,
        own: RowState?
    ) async throws -> Saved {
        if row.status == "posted", row.isTransfer, row.hasLinkedOriginals {
            let body: [String: JSONValue] = [
                "category": .string(value), "account": .string(account),
            ]
            return .review(try await preview(row.id, body, memo: nil))
        }
        if asksPartners, let target = RowFields.account(value), row.canLinkPartner,
            let found = await partners(of: row, on: target), !found.rows.isEmpty
        {
            return .partners(found, target: target)
        }
        struct Answer: Decodable {
            /// Of a posted row's corrected copy.
            let id: String?
            let suggestionID: String?

            enum CodingKeys: String, CodingKey {
                case id
                case suggestionID = "suggestion_id"
            }
        }
        let answer: APIAnswer
        do {
            let request = RegisterWrites.category(row.id, value, account: account)
            answer = try await send(row, request, own: own)
        } catch let refusal as PurserError {
            // An edit that would undo a match is refused here, and can be reviewed. The refusal has
            // no code of its own; a preview that is refused as well tells it from the others.
            guard case .refused(status: 422, _, _, _, _) = refusal, row.status == "posted",
                value != CategoryChoice.securitiesTrade,
                let review = try? await preview(
                    row.id, ["category": .string(value), "account": .string(account)],
                    memo: nil)
            else { throw refusal }
            return .review(review)
        }
        let saved = try? answer.decode(Answer.self)
        let change =
            value == row.categoryValue
            ? nil : recategorized(row, now: saved?.id ?? row.id, account: account)
        guard value == CategoryChoice.securitiesTrade, saved?.suggestionID != nil
        else { return .done(notice: nil, change: change) }
        return .done(
            notice: "Marked as a securities trade. A rule for rows like this one is waiting in "
                + "Needs Attention.", change: change)
    }

    /// Keeps the category Purser chose, when the bank posts the row.
    public func confirmCategory(_ row: RegisterTransaction) async throws {
        try await send(
            row, RegisterWrites.category(row.id, row.categoryValue, account: accountPath))
    }

    // MARK: Posted rows

    private func preview(_ id: String, _ body: [String: JSONValue], memo: String?) async throws
        -> PostedReview
    {
        guard let context = page?.context else { throw CancellationError() }
        let preview = try await Self.catchingStale {
            try await client.write(RegisterWrites.previewEdit(id, body)).decode(EditPreview.self)
        }
        return PostedReview(preview, of: id, body: body, memo: memo, in: context)
    }

    /// Makes the edit that was reviewed. Pressed again after a failure, it is still made once.
    @discardableResult public func apply(_ review: PostedReview) async throws -> EditNotice {
        try await change(review.id) {
            let done = try await Self.catchingStale {
                try await client.write(review.request).decode(EditResult.self)
            }
            page?.touched(done.transactionID)
            let edit = edited(done)
            guard let memo = review.memo else { return edit }
            do {
                _ = try await client.write(RegisterWrites.memo(done.transactionID, memo))
            } catch { throw MemoNotSaved(reason: ErrorWords(error).sentence, edit: edit) }
            return edit
        }
    }

    private static func catchingStale<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() } catch let error as PurserError {
            guard case .refused(status: 409, _, _, _, _) = error else { throw error }
            throw StaleEdit(sentence: ErrorWords(error).sentence)
        }
    }

    // MARK: Splits

    /// The lines to edit: the row's own, or two to start with.
    public func split(_ row: RegisterTransaction) async throws -> SplitDraft {
        guard row.splitLines > 0 else { return try SplitDraft(row, account: accountPath) }
        let saved = try await client.get(.get("/transactions/\(row.id)"), as: SavedSplit.self)
        guard let draft = SplitDraft(saved) else {
            throw PurserError.unreadable("a split without its lines")
        }
        return draft
    }

    /// The lines of a recommended split, to change before it is accepted.
    public func split(of recommended: RecommendedSplit, _ row: RegisterTransaction) async throws
        -> SplitDraft
    {
        struct Card: Decodable {
            struct Draft: Decodable { let lines: [SavedSplit.Line] }
            let draft: Draft
        }
        let card = try await client.get(.get("/suggestions/\(recommended.id)"), as: Card.self)
        return try SplitDraft(
            card.draft.lines, total: row.amount, account: row.accountPath ?? accountPath)
    }

    public func save(_ draft: SplitDraft, of row: RegisterTransaction) async throws -> Saved {
        if draft.isSaved, row.status == "posted" {
            return .review(try await preview(row.id, draft.correction, memo: nil))
        }
        try await send(row, RegisterWrites.split(row.id, draft.body(reviewed: false)))
        return .done(notice: nil)
    }

    public func removeSplit(_ row: RegisterTransaction) async throws {
        try await send(row, RegisterWrites.removeSplit(row.id))
    }

    /// The bank rows on a line's account that could be the line's.
    public func backing(_ line: SplitDraft.Line, of row: RegisterTransaction) async throws
        -> [BackingChoice]
    {
        guard let account = line.account, let wanted = line.wanted, let context = page?.context
        else { return [] }
        return try await client.get(
            .get(
                "/transactions/\(row.id)/split/candidates",
                query: [("account", account), ("amount", wanted.string)]), as: BackingRows.self
        ).candidates.map { BackingChoice($0, in: context) }
    }

    /// What the server says of a line that moves money to another account.
    public func state(of line: SplitDraft.Line) -> SplitLineState? {
        page?.context.flatMap { SplitLineState(line, in: $0) }
    }

    public func release(_ release: SplitLineState.Release, of row: RegisterTransaction) async throws
    {
        switch release {
        case .detach(let suggestion):
            try await send(row.id, RegisterWrites.undoSuggestion(suggestion))
        case .unmerge(let merge, _, _): try await send(row.id, RegisterWrites.unmerge(merge))
        }
    }

    // MARK: Recommendations

    /// Matches the row to what it pays. Returns the bank's text when the schedule could know it.
    public func confirm(_ match: RecommendedMatch) async throws -> BankTextQuestion? {
        let answer = try await send(match.postedID, RegisterWrites.confirmMatch(match.id))
        matches[match.postedID] = nil
        onRecommendations?()
        return bankText(in: answer, label: match.scheduleName ?? match.expectedPayee)
    }

    public func reject(_ match: RecommendedMatch) async throws {
        try await send(match.postedID, RegisterWrites.rejectMatch(match.id))
        matches[match.postedID] = nil
        onRecommendations?()
    }

    /// Links two rows into one transfer. Returns the rule that was made for the next ones.
    @discardableResult
    public func link(_ pair: TransferPair, _ options: LinkOptions) async throws -> String? {
        try await link(outgoing: pair.outgoingID, incoming: pair.incomingID, options)
    }

    func link(outgoing: String, incoming: String, _ options: LinkOptions) async throws
        -> String?
    {
        struct Answer: Decodable {
            let ruleID: String?

            enum CodingKeys: String, CodingKey { case ruleID = "rule_id" }
        }
        let answer = try await send(
            outgoing,
            RegisterWrites.link(outgoing: outgoing, incoming: incoming, options))
        forget(outgoing, incoming)
        return (try? answer.decode(Answer.self))?.ruleID
    }

    public func reject(_ pair: TransferPair) async throws {
        try await send(pair.outgoingID, RegisterWrites.reject(pair))
        forget(pair.outgoingID, pair.incomingID)
    }

    private func forget(_ ids: String...) {
        for id in ids { pairs[id] = nil }
        onRecommendations?()
    }

    public enum SplitDecision: Sendable {
        case accept
        case edited(SplitDraft)
        case snooze
        case reject
        /// No more suggestions for this payee on this account.
        case never
    }

    public func decide(
        _ split: RecommendedSplit, _ decision: SplitDecision, of row: RegisterTransaction
    ) async throws {
        let body: JSONValue =
            switch decision {
            case .accept: ["decision": "accept", "reject_scope": "exact"]
            case .edited(let draft): draft.decision
            case .snooze: ["decision": "snooze", "reject_scope": "exact"]
            case .reject: ["decision": "reject", "reject_scope": "exact"]
            case .never: ["decision": "reject", "reject_scope": "counterparty"]
            }
        try await send(row.id, RegisterWrites.decide(split.id, body))
    }

    // MARK: One row

    public func void(_ row: RegisterTransaction, note: String) async throws {
        try await send(row, RegisterWrites.void(row.id, note: note))
    }

    public func restore(_ row: RegisterTransaction) async throws {
        try await send(row.id, RegisterWrites.restore(row.id))
    }

    public func delete(_ row: RegisterTransaction) async throws {
        try await send(row, RegisterWrites.delete(row.id))
    }

    public func post(_ row: RegisterTransaction) async throws {
        try await send(row, RegisterWrites.post(row.id))
    }

    public func unlink(_ row: RegisterTransaction) async throws {
        try await send(row.id, RegisterWrites.unlink(row.id))
    }

    public func unmerge(_ row: RegisterTransaction) async throws {
        guard let merge = row.merge?.mergeID else { return }
        try await send(row.id, RegisterWrites.unmerge(merge))
    }

    public func reverseValueChange(_ row: RegisterTransaction) async throws {
        try await send(row.id, RegisterWrites.reverseValueChange(row.id))
    }

    public func acceptAdjustment(_ row: RegisterTransaction, note: String) async throws {
        try await send(row.id, RegisterWrites.acceptAdjustment(row.id, note: note))
    }

    /// Asks the AI model for the row's category.
    public func askModel(_ row: RegisterTransaction) async throws -> ModelReply {
        let account = try accountPath
        // The model may take minutes; the row is edited and saved meanwhile.
        let answer = try await change(row.id, as: "ask \(row.id)") {
            try await client.write(RegisterWrites.askModel(row.id)).decode(ModelAnswers.self)
        }
        guard let result = answer.results.first, let context = page?.context else {
            return ModelReply(words: "AI gave no usable answer. Nothing changed.", change: nil)
        }
        return ModelReply(
            words: result.words(
                context.names, moneyIn: row.isMoneyIn, values: context.values),
            change: result.outcome == "changed"
                ? recategorized(row, now: row.id, account: account) : nil)
    }

    // MARK: Occurrences

    /// Returns what the person should know when the occurrence is not entered yet.
    public func enter(_ row: RegisterTransaction) async throws -> String? {
        struct Answer: Decodable { let status: String }
        let answer = try await send(row.id, RegisterWrites.enter(row.id))
        return (try? answer.decode(Answer.self))?.status == "expected"
            ? "Waiting for review of the proposed match." : nil
    }

    public func skip(_ row: RegisterTransaction) async throws {
        try await send(row.id, RegisterWrites.skip(row.id))
    }

    /// Changes one occurrence. Nothing is sent, and nothing pinned, when nothing differs.
    public func override(_ row: RegisterTransaction, amount: Money?, date: LedgerDay) async throws {
        var body: [String: JSONValue] = [:]
        if let amount, amount != row.amount {
            guard let values = page?.sessionValues else { throw CancellationError() }
            guard amount.isStorable, !amount.isZero else { throw RowProblem.amount(values) }
            body["amount"] = .string(amount.string)
            body["account"] = .string(try accountPath)
        }
        if date != row.date { body["date"] = .day(date) }
        if !body.isEmpty { try await send(row, RegisterWrites.update(row.id, body)) }
    }

    /// Matches a planned row to the bank row that paid it.
    func pay(_ row: RegisterTransaction, with bankRow: String) async throws -> BankTextQuestion? {
        let answer = try await send(row.id, RegisterWrites.pay(row.id, with: bankRow))
        return bankText(
            in: answer, label: row.schedule?.name ?? row.payee ?? row.description)
    }

    func link(_ row: RegisterTransaction, toBankTransfer id: String) async throws {
        try await send(row.id, RegisterWrites.linkExpected(row.id, to: id))
    }

    /// Whether the bank's own words should pay the schedule's next occurrences too.
    public struct BankTextQuestion: Hashable, Sendable, Identifiable {
        public let schedule: String
        public let label: String
        public let text: String
        public var id: String { schedule }

        /// As long as the server keeps.
        public static let longest = 200
        public static let title = "Also match this bank text next time?"

        public func done(_ text: String) -> String {
            "\(label) now also matches the bank text \(text)."
        }
    }

    private func bankText(in answer: APIAnswer, label: String?) -> BankTextQuestion? {
        struct Answer: Decodable {
            let bankText: BankTextOffer?

            enum CodingKeys: String, CodingKey { case bankText = "bank_text" }
        }
        guard let offer = (try? answer.decode(Answer.self))?.bankText,
            let text = offer.offer?.nonblank
        else { return nil }
        return BankTextQuestion(
            schedule: offer.scheduleID, label: label ?? "The schedule", text: text)
    }

    public func add(_ text: String, to question: BankTextQuestion) async throws {
        try await send(
            question.schedule, RegisterWrites.addBankText(schedule: question.schedule, text))
        reads.refresh("/schedules/\(question.schedule)", "/schedules")
    }
}

extension RegisterTransaction {
    /// Whether making it a transfer could link it to a row on the other account.
    fileprivate var canLinkPartner: Bool {
        !waitingForBank && (status == "posted" || status == "pending") && !isTransfer
            && splitLines == 0
    }
}
