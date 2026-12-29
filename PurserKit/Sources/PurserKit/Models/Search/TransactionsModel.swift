import Foundation
import Observation

/// Transactions without its views: the rows of every account under the filters and the order that
/// are chosen, and what the selection adds up to.
///
/// What the page draws is observed. What the table is told arrives through the closures, because a
/// table takes changes and not states.
@MainActor @Observable public final class TransactionsModel {
    public var filters: TransactionFilters { didSet { if filters != oldValue { newList() } } }
    /// Set it before `start` to the order the table remembers.
    public var order = RegisterOrder() { didSet { if order != oldValue { newList() } } }

    /// The rows the list has. Nil until its first page is there.
    public private(set) var total: Int?
    public private(set) var didYouMean: String?
    /// Why the list has no rows to show.
    public private(set) var listProblem: ErrorWords?
    /// A new row that was saved and is not among the rows that are shown.
    public private(set) var unseen: AddedRow?
    /// How many rows need review in the accounts that are looked at.
    public private(set) var reviewCount = 0

    public let accounts: RowAccounts
    public let asker: CategoryAsker
    @ObservationIgnored public let changes: RowChanges
    @ObservationIgnored public let editors: AccountEditors

    /// A row that was just added.
    public struct AddedRow: Hashable, Sendable {
        public let id: String
        /// Its account's identifier.
        public let account: String

        public init(id: String, account: String) {
            self.id = id
            self.account = account
        }
    }

    // MARK: To the table

    /// The rows are of another list from now on. `keepsSelection` where only their order differs.
    @ObservationIgnored public var onList: ((_ keepsSelection: Bool) -> Void)?
    @ObservationIgnored public var onPage: ((RegisterList.Page) -> Void)?
    /// Every row is written differently: the names, the day or the formats changed.
    @ObservationIgnored public var onContext: (() -> Void)?
    @ObservationIgnored public var onFailure: ((Range<Int>) -> Void)?
    /// Select this row and scroll to it.
    @ObservationIgnored public var onReveal: ((String) -> Void)?
    /// Rows that changed begin to glow, or stop: `change(on:)` has other words then.
    @ObservationIgnored public var onGlow: ((Set<String>, _ isLit: Bool) -> Void)?
    @ObservationIgnored public var onTotals: (() -> Void)?

    @ObservationIgnored public private(set) var list: RegisterList?
    @ObservationIgnored private let reads: Reads
    @ObservationIgnored private let totaller: SelectionTotaller
    @ObservationIgnored private let glow = RowGlow<RegisterTransaction>()
    @ObservationIgnored private var notices: Watch?
    @ObservationIgnored private var review: (request: APIRequest, watch: Watch)?
    @ObservationIgnored private var typing: Task<Void, Never>?
    /// The row that is waited for, and whether it is selected when it comes.
    @ObservationIgnored private var awaited: (id: String, isSelected: Bool)?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private let patience: Duration
    @ObservationIgnored private var isPaused = false

    /// How long typing in the search field has to rest: the web's.
    static let pause = Duration.milliseconds(250)

    /// Nil without a server, when there is no page to show.
    public convenience init?(
        filters: TransactionFilters = TransactionFilters(), session: AppSession
    ) { self.init(filters: filters, session: session, patience: .seconds(3)) }

    /// `patience` is how long a new row may take to come into the list before the page says that it
    /// is not there.
    init?(filters: TransactionFilters, session: AppSession, patience: Duration) {
        guard let client = session.client, let reads = session.reads else { return nil }
        self.filters = filters
        self.reads = reads
        self.patience = patience
        accounts = RowAccounts(session: session, reads: reads)
        asker = CategoryAsker(client: client, reads: reads)
        changes = RowChanges(session: session, client: client, reads: reads, accounts: accounts)
        editors = AccountEditors(
            accounts: accounts, changes: changes, client: client, reads: reads)
        totaller = SelectionTotaller(client: client)
    }

    isolated deinit {
        typing?.cancel()
        waiting?.cancel()
    }

    // MARK: Reading

    /// Reads the page, once.
    public func start() {
        guard notices == nil else { return }
        glow.follow { [weak self] in self?.onGlow?($0, $1) }
        totaller.onChange = { [weak self] in self?.onTotals?() }
        accounts.onChange = { [weak self] isFirst in
            guard let self else { return }
            if isFirst { showAgain() } else { onContext?() }
        }
        accounts.start()
        asker.start()
        notices = reads.onChange { [weak self] in self?.note($0) }
        newList()
    }

    /// While nobody can see the page.
    public func pause() {
        isPaused = true
        for watch in [notices, review?.watch] { watch?.pause() }
        accounts.pause()
        editors.pause()
        asker.pause()
        list?.pause()
    }

    public func resume() {
        isPaused = false
        for watch in [notices, review?.watch] { watch?.resume() }
        accounts.resume()
        editors.resume()
        asker.resume()
        list?.resume()
    }

    /// Every page that was read, as the first time.
    private func showAgain() {
        for page in list?.pagesRead ?? [] {
            onPage?(
                RegisterList.Page(
                    rows: page.rows, offset: page.offset, total: list?.total ?? page.rows.count,
                    didYouMean: nil, previous: nil))
        }
    }

    private func newList() {
        guard notices != nil else { return }
        countReviews()
        let query = filters.query
        let isSorted = list.map { $0.query.elementsEqual(query, by: ==) } ?? false
        // Only the newest list has these closures: an older answer has nobody to tell.
        list?.onPage = nil
        list?.onFailure = nil
        let new = RegisterList(reads: reads, query: query, order: order)
        new.onPage = { [weak self] in self?.take($0) }
        new.onFailure = { [weak self] range, error in self?.failed(range, error) }
        list = new
        total = nil
        didYouMean = nil
        listProblem = nil
        glow.clear()
        unseen = nil
        if !isSorted { asker.forget() }
        onList?(isSorted)
        if isPaused { new.pause() }
        new.start()
    }

    private func countReviews() {
        let request = filters.reviewCount
        guard request != review?.request else { return }
        let watch = reads.watch(request, as: RegisterPage.self) { [weak self] in
            if let page = try? $0.get() { self?.reviewCount = page.total ?? 0 }
        }
        if isPaused { watch.pause() }
        review = (request, watch)
    }

    /// The table wants these rows. Until the first page has come, it is on its way.
    public func read(_ range: Range<Int>) {
        guard let list, list.total != nil else {
            onFailure?(range)
            return
        }
        list.read(range)
    }

    /// Asks again for what could not be read.
    public func tryAgain() { newList() }

    private func take(_ page: RegisterList.Page) {
        total = page.total
        listProblem = nil
        if page.offset == 0 { didYouMean = page.didYouMean }
        guard accounts.isReady else { return }
        onPage?(page)
        if let previous = page.previous {
            glow.apply(old: previous, new: page.rows, notice: nil) { [weak self] old, new in
                old != new && self?.changes.isOwn(new.id) != true
            }
            if previous != page.rows { totaller.again() }
        }
        meetAwaited()
    }

    private func failed(_ range: Range<Int>, _ error: PurserError) {
        if total == nil { listProblem = ErrorWords(error) }
        onFailure?(range)
    }

    private func note(_ notice: ChangeNotice) {
        list?.note(notice)
        let rows = notice.rows.filter { !changes.isOwn($0.id) }
        if notice.isBulk || !rows.isEmpty {
            glow.expect(
                ChangeNotice(rows: rows, agentName: notice.agentName, isBulk: notice.isBulk),
                in: list?.pagesRead.flatMap(\.rows) ?? [])
        }
        totaller.again()
    }

    /// While a row glows with a change: the agent that made it, and what the row said before.
    public func change(on row: RegisterTransaction, in context: RegisterContext) -> String? {
        glow.state(of: row.id)?.words(now: row, in: context, withBalance: false)
    }

    // MARK: A new row

    /// Selects a row that was just added, once the list has it. The filters stay as they are: where
    /// they leave the row out, or it stands further down than was read, the page says so.
    public func reveal(_ row: AddedRow) { reveal(row.id) { $0.unseen = row } }

    /// Selects a row once the list has it, if that is soon.
    public func reveal(_ id: String) { reveal(id) { _ in } }

    private func reveal(_ id: String, otherwise: @escaping (TransactionsModel) -> Void) {
        unseen = nil
        awaited = (id, true)
        waiting?.cancel()
        meetAwaited()
        guard awaited != nil else { return }
        waiting = Task { [weak self, patience] in
            try? await Task.sleep(for: patience)
            guard !Task.isCancelled, let self, awaited?.id == id else { return }
            awaited = nil
            otherwise(self)
        }
    }

    /// The person went on to another row, which stays selected when the one that is waited for comes.
    public func keepSelection() { awaited?.isSelected = false }

    public func forgetUnseen() { unseen = nil }

    private func meetAwaited() {
        guard accounts.isReady, let list, let id = awaited?.id ?? unseen?.id,
            list.pagesRead.contains(where: { $0.rows.contains { $0.id == id } })
        else { return }
        // It came after all: the person may be at something else by now.
        unseen = nil
        guard let awaited else { return }
        self.awaited = nil
        waiting?.cancel()
        if awaited.isSelected { onReveal?(awaited.id) }
    }

    // MARK: Filtering

    /// What the search field holds, as it is typed. An empty field shows everything at once.
    public func search(_ text: String) {
        typing?.cancel()
        typing = nil
        if text == filters.rows.search { return }
        if text.isEmpty {
            filters.rows.search = ""
            return
        }
        typing = Task { [weak self] in
            try? await Task.sleep(for: Self.pause)
            if !Task.isCancelled { self?.filters.rows.search = text }
        }
    }

    /// Takes every filter away but the view. The page empties its search field too.
    public func clearFilters() {
        typing?.cancel()
        filters = filters.cleared
    }

    // MARK: The selection

    public var totals: SelectionTotaller.State { totaller.state }

    public func select(_ picked: SelectionTotals.Picked) {
        totaller.show(picked, query: filters.query)
    }
}
