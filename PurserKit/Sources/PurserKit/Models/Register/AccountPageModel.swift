import Foundation
import Observation
import PurserAPI

/// An account's page without its views: the account, its register under the filters and order that
/// are chosen, the selection's total, and the row a link names.
///
/// What the page draws is observed. What the table is told arrives through `onList`, `onPage`,
/// `onFailure`, `onReveal` and `onGlow`, because a table takes changes and not states.
@MainActor @Observable public final class AccountPageModel {
    /// What became of a linked transaction that is not on this account's page.
    public enum Link: Hashable, Sendable {
        /// It is on another account now.
        case moved(account: String, transaction: String)
        case failed(String)
    }

    public let id: String
    public private(set) var account: RegisterAccount?
    /// Why the account did not load. What was read before still stands.
    public private(set) var problem: ErrorWords?
    /// When the account's bank connection last brought anything.
    public private(set) var bankSync = AppSession.BankSync.none
    /// How many of its rows need review, whatever is filtered.
    public private(set) var reviewCount = 0
    public private(set) var olderEntries: [OlderSplitEntries.Entry] = []
    /// `Kept Harbor Hardware, Dec 3: it stays as recorded.`
    public private(set) var kept: String?
    public private(set) var link: Link?

    /// What rows are written with. Nil until the account and the names are read.
    public private(set) var context: RegisterContext?
    /// The rows the list has. Nil until its first page is there.
    public private(set) var total: Int?
    public private(set) var didYouMean: String?
    /// Why the list has no rows to show.
    public private(set) var listProblem: ErrorWords?

    /// The balance chart: nil until the account's type is known.
    /// What the account itself said before a change of a moment ago.
    public private(set) var accountChange: AccountChange?
    public var chart: ChartRequest? {
        didSet {
            guard let chart, let oldValue, let account, chart.forecast != oldValue.forecast
            else { return }
            memory.remember(chart.forecast, type: account.type)
        }
    }
    /// A chart as a window shows it, for it to restore.
    public struct SavedChart: Codable, Equatable, Sendable {
        var history: String?
        var forecast: Int?
    }
    @ObservationIgnored private var awaitedChart: SavedChart?

    /// Nil until the account is read.
    public var savedChart: SavedChart? {
        chart.map { SavedChart(history: $0.history, forecast: $0.forecast) } ?? awaitedChart
    }

    public func restore(chart: SavedChart) { awaitedChart = chart }

    public var filters: RegisterFilters { didSet { if filters != oldValue { filtersChanged() } } }
    /// Set it before `start` to the order the table remembers.
    public var order = RegisterOrder() { didSet { if order != oldValue { newList() } } }

    // MARK: To the table

    /// The rows are of another list from now on. `keepsSelection` where only their order differs.
    @ObservationIgnored public var onList: ((_ keepsSelection: Bool) -> Void)?
    @ObservationIgnored public var onPage: ((RegisterList.Page) -> Void)?
    /// Every row is written differently: the names, the day or the formats changed.
    @ObservationIgnored public var onContext: (() -> Void)?
    @ObservationIgnored public var onFailure: ((Range<Int>) -> Void)?
    /// Select this row and scroll to it; it is on its way.
    @ObservationIgnored public var onReveal: ((String) -> Void)?
    /// Rows that changed begin to glow, or stop: `change(on:)` has other words then.
    @ObservationIgnored public var onGlow: ((Set<String>, _ isLit: Bool) -> Void)?
    @ObservationIgnored public var onTotals: (() -> Void)?

    @ObservationIgnored public private(set) var list: RegisterList?
    @ObservationIgnored private let session: AppSession
    @ObservationIgnored private let client: PurserClient
    @ObservationIgnored private let reads: Reads
    @ObservationIgnored private let memory: ForecastMemory
    @ObservationIgnored private let totaller: SelectionTotaller
    @ObservationIgnored private let glow = RowGlow<RegisterTransaction>()
    @ObservationIgnored private let accountGlow = RowGlow<RegisterAccount>()
    /// Changes the rows; this model only reads them and marks them.
    @ObservationIgnored public private(set) lazy var editor = RegisterEditor(
        page: self, client: client, reads: reads)

    @ObservationIgnored private var watches: [Watch] = []
    @ObservationIgnored private var olderWatch: Watch?
    @ObservationIgnored private(set) var categories: [Components.Schemas.AccountOut]?
    @ObservationIgnored private(set) var accounts: [Components.Schemas.AccountOut]?
    @ObservationIgnored private var connections: [Components.Schemas.ConnectionOut] = []
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var typing: Task<Void, Never>?
    @ObservationIgnored private var finding: Task<Void, Never>?
    @ObservationIgnored private var linked: String?
    /// How many days of forecast a link asks for, 0 for none. It is not remembered as a choice.
    @ObservationIgnored private let askedForecast: Int?
    @ObservationIgnored private var isPaused = false
    /// Rows this page changed itself a moment ago: a person knows what they clicked.
    @ObservationIgnored private var own: [String: ContinuousClock.Instant] = [:]

    /// How long typing in the search field has to rest: the web's.
    static let pause = Duration.milliseconds(250)

    /// Nil without a server, when there is no page to show.
    public init?(
        account id: String, transaction: String? = nil,
        filters: RegisterFilters = RegisterFilters(), forecast: Int? = nil, session: AppSession,
        defaults: UserDefaults? = nil
    ) {
        guard let client = session.client, let reads = session.reads else { return nil }
        self.id = id
        self.session = session
        self.client = client
        self.reads = reads
        linked = transaction
        self.filters = filters
        askedForecast = forecast
        memory = ForecastMemory(defaults ?? session.preferences)
        totaller = SelectionTotaller(client: client)
    }

    isolated deinit {
        following?.cancel()
        typing?.cancel()
        finding?.cancel()
    }

    // MARK: Reading

    /// Reads the page, once.
    public func start() {
        guard watches.isEmpty else { return }
        typealias Account = Components.Schemas.AccountOut
        glow.follow { [weak self] in self?.onGlow?($0, $1) }
        accountGlow.follow { [weak self] _, _ in self?.sayAccountChange() }
        totaller.onChange = { [weak self] in self?.onTotals?() }
        watches = [
            reads.watch(.get("/accounts/\(id)"), as: RegisterAccount.self) { [weak self] in
                self?.take($0)
            },
            reads.watch(.get("/categories"), as: [Account].self) { [weak self] in
                // Without the names a path still shows its last part.
                self?.categories = (try? $0.get()) ?? self?.categories ?? []
                self?.refreshContext()
            },
            reads.watch(
                .get(
                    "/accounts", query: [("include_hidden", "true"), ("include_closed", "true")]),
                as: [Account].self
            ) { [weak self] in
                self?.accounts = (try? $0.get()) ?? self?.accounts ?? []
                self?.refreshContext()
            },
            reads.watch(.get("/connections"), as: [Components.Schemas.ConnectionOut].self) {
                [weak self] in
                guard let self, let connections = try? $0.get() else { return }
                self.connections = connections
                refreshSync()
            },
            reads.watch(RegisterFilters.reviewCount(account: id), as: RegisterPage.self) {
                [weak self] in
                if let page = try? $0.get() { self?.reviewCount = page.total ?? 0 }
            },
            reads.onChange { [weak self] in self?.note($0) },
        ]
        editor.start()
        following = Task { [weak self, session] in
            struct Seen: Equatable, Sendable {
                let today: LedgerDay?
                let zone: TimeZone
            }
            for await _ in Observations({
                Seen(today: session.today, zone: session.values.timeZone)
            }) {
                self?.dayChanged()
            }
        }
        if let linked { find(linked) } else { newList() }
    }

    /// While nobody can see the page.
    public func pause() {
        isPaused = true
        for watch in watches + [olderWatch].compactMap(\.self) { watch.pause() }
        editor.pause()
        list?.pause()
    }

    public func resume() {
        isPaused = false
        for watch in watches + [olderWatch].compactMap(\.self) { watch.resume() }
        editor.resume()
        list?.resume()
    }

    private func take(_ result: Result<RegisterAccount, PurserError>) {
        switch result {
        case .failure(let error): problem = ErrorWords(error)
        case .success(let account):
            problem = nil
            let old = self.account
            self.account = account
            if let old {
                accountGlow.apply(old: [old], new: [account], notice: nil) { [session] in
                    AccountChange.differs($0, $1, session.values, today: session.today)
                }
            }
            if chart == nil {
                var opening = memory.opening(account)
                if let askedForecast, !account.isClosed {
                    opening.forecast = askedForecast == 0 ? nil : askedForecast
                }
                if let awaitedChart {
                    let days = awaitedChart.forecast
                    opening.forecast =
                        account.isClosed || !ChartRequest.forecastLengths.contains(days)
                        ? nil : days
                    opening.history = awaitedChart.history
                }
                chart = opening
            }
            refreshSync()
            refreshContext()
            readOlderEntries()
        }
    }

    private func refreshSync() {
        guard let own = account?.connectionID,
            let connection = connections.first(where: { $0.id == own })
        else {
            bankSync = .none
            return
        }
        bankSync = AppSession.sync([connection])
    }

    private func refreshContext() {
        guard let account, let categories, let accounts else { return }
        let isFirst = context == nil
        context = RegisterContext(
            accountPath: account.path, currency: account.currency, hasFeed: account.hasFeed,
            names: PathNames(categories + accounts), values: session.values, today: session.today)
        if isFirst {
            for page in list?.pagesRead ?? [] { show(page, of: list) }
        } else {
            onContext?()
        }
    }

    private func show(
        _ page: (offset: Int, rows: [RegisterTransaction]), of list: RegisterList?
    ) {
        onPage?(
            RegisterList.Page(
                rows: page.rows, offset: page.offset, total: list?.total ?? page.rows.count,
                didYouMean: nil, previous: nil))
    }

    /// Only an account with a bank feed has them, and only Not Cleared lists them.
    private func readOlderEntries() {
        guard olderWatch == nil, filters.view == .notCleared, account?.hasFeed == true else {
            return
        }
        olderWatch = reads.watch(
            OlderSplitEntries.request(account: id), as: [OlderSplitEntries].self
        ) { [weak self] in
            guard let self, let groups = try? $0.get() else { return }
            olderEntries = OlderSplitEntries.entries(groups, account: id)
        }
    }

    // MARK: The list

    /// The list's own query, which the selection's total is asked with too.
    private var query: [(String, String)] { filters.query(account: id, today: session.today) }

    private func filtersChanged() {
        kept = nil
        link = nil
        readOlderEntries()
        newList()
    }

    /// Pending and Posted end today, and the day is read after the first rows are asked for.
    private func dayChanged() {
        if let list, !list.query.elementsEqual(query, by: ==) { newList() }
        refreshContext()
    }

    private func newList() {
        guard !watches.isEmpty, finding == nil else { return }
        let isSorted = list.map { $0.query.elementsEqual(query, by: ==) } ?? false
        let new = RegisterList(reads: reads, query: query, order: order)
        new.onPage = { [weak self] in self?.take($0) }
        new.onFailure = { [weak self] range, error in self?.failed(range, error) }
        list = new
        total = nil
        didYouMean = nil
        listProblem = nil
        glow.clear()
        onList?(isSorted)
        if isPaused { new.pause() }
        new.start()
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
    public func tryAgain() {
        if account == nil { reads.refresh("/accounts/\(id)") }
        newList()
    }

    private func take(_ page: RegisterList.Page) {
        total = page.total
        listProblem = nil
        if page.offset == 0 { didYouMean = page.didYouMean }
        guard context != nil else { return }
        onPage?(page)
        if let previous = page.previous {
            glow.apply(old: previous, new: page.rows, notice: nil) { [weak self] old, new in
                old != new && self?.isOwn(new.id) != true
            }
            if previous != page.rows { totaller.again() }
        }
    }

    private func failed(_ range: Range<Int>, _ error: PurserError) {
        if total == nil { listProblem = ErrorWords(error) }
        onFailure?(range)
    }

    private func note(_ notice: ChangeNotice) {
        list?.note(notice)
        let rows = notice.rows.filter { !isOwn($0.id) }
        if notice.isBulk || !rows.isEmpty {
            glow.expect(
                ChangeNotice(rows: rows, agentName: notice.agentName, isBulk: notice.isBulk),
                in: list?.pagesRead.flatMap(\.rows) ?? [])
        }
        let named = notice.rows.filter { $0.id.lowercased() == id.lowercased() }
        if notice.isBulk || !named.isEmpty {
            accountGlow.expect(
                ChangeNotice(rows: named, agentName: notice.agentName, isBulk: notice.isBulk),
                in: account.map { [$0] } ?? [])
        }
        totaller.again()
    }

    private func sayAccountChange() {
        accountChange = account.flatMap { account in
            accountGlow.state(of: account.id).map {
                AccountChange($0, now: account, session.values, today: session.today)
            }
        }
    }

    /// While a row glows with a change: the agent that made it, and what the row said before.
    public func change(on row: RegisterTransaction, in context: RegisterContext) -> String? {
        glow.state(of: row.id)?.words(now: row, in: context, withBalance: order.showsBalances)
    }

    /// The page changed this row itself.
    func touched(_ id: String) { own[id] = .now }

    var canWrite: Bool { session.person?.canWrite != false }
    var today: LedgerDay? { session.today }
    var sessionValues: Values { session.values }

    private func isOwn(_ id: String) -> Bool {
        own[id].map { ContinuousClock.now - $0 < .seconds(5) } ?? false
    }

    // MARK: Filtering

    /// What the search field holds, as it is typed. An empty field shows everything at once.
    public func search(_ text: String) {
        typing?.cancel()
        typing = nil
        if text == filters.search { return }
        if text.isEmpty {
            filters.search = ""
            return
        }
        typing = Task { [weak self] in
            try? await Task.sleep(for: Self.pause)
            if !Task.isCancelled { self?.filters.search = text }
        }
    }

    /// A day of the chart: a day ahead is in Upcoming, where its plans are.
    public func show(_ day: LedgerDay) {
        var filters = filters
        if let today = session.today, day > today {
            filters.view = .upcoming
        } else if filters.view == .upcoming {
            filters.view = .all
        }
        filters.dates = DayRange(start: day, end: day)
        self.filters = filters
    }

    /// The summary's link: every row that is not cleared, whatever was filtered.
    public func showNotCleared() {
        typing?.cancel()
        filters = RegisterFilters(view: .notCleared)
    }

    // MARK: The selection

    public var totals: SelectionTotaller.State { totaller.state }

    public func select(_ picked: SelectionTotals.Picked) { totaller.show(picked, query: query) }

    // MARK: A linked row

    /// Selects a row that was just added. When the list as it is shown has no place for it on the
    /// pages that were read, its place is looked for, as for a link.
    public func reveal(_ row: String, on day: LedgerDay) {
        let read = list?.pagesRead.first { $0.offset == 0 }?.rows
        let isInView =
            filters == RegisterFilters() && order == RegisterOrder()
            && today.map { day <= $0 } == true
            && (list?.total == read?.count || read?.last.map { $0.date < day } == true)
        if isInView { onReveal?(row) } else { find(row) }
    }

    /// The person went on to another row: the list stays as it is, and one that was just added is
    /// not looked for any more. A link's row still is.
    public func keepSelection() {
        guard linked == nil, let finding else { return }
        finding.cancel()
        self.finding = nil
        // What was filtered or sorted meanwhile has waited for it.
        if let list, list.order != order || !list.query.elementsEqual(query, by: ==) { newList() }
    }

    private func find(_ id: String) {
        finding = Task { [weak self, client, account = self.id, session] in
            var place: RegisterPlace?
            var row: LinkedTransaction?
            var problem: String?
            do {
                let found = try await client.get(
                    RegisterPlace.row(id, account: account), as: LinkedTransaction.self)
                row = found
                if found.isOn(account) {
                    place = try await RegisterPlace.find(
                        found, account: account, today: session.today, client: client)
                }
            } catch {
                problem = ErrorWords(error).sentence
            }
            guard !Task.isCancelled else { return }
            self?.found(row, at: place, problem)
        }
    }

    private func found(_ row: LinkedTransaction?, at place: RegisterPlace?, _ problem: String?) {
        // Its place is known in the usual order only.
        if place != nil { order = RegisterOrder() }
        if let place { filters = place.filters }
        finding = nil
        linked = nil
        newList()
        if let row, let place {
            onReveal?(row.id)
            // The page of the table that has the row, once the list's length is known.
            let start = place.index / Self.page * Self.page
            list?.read(start..<start + Self.page)
        } else if let row, !row.isOn(id), let home = row.home {
            link = .moved(account: home, transaction: row.id)
        } else if let problem {
            link = .failed(problem)
        }
    }

    /// Rows in one read of the table.
    private static let page = 200

    // MARK: Changes

    /// Whether every one of these rows takes the mark, and which: true marks them cleared.
    public func marking(_ rows: [RegisterTransaction]) -> Bool? {
        guard canWrite, let context, !rows.isEmpty else { return nil }
        let toggles = rows.map { ClearedMark($0, in: context)?.toggled }
        if toggles.contains(where: { $0 == nil }) { return nil }
        return toggles.contains(true)
    }

    /// Marks the rows, or takes their marks away, one after another.
    public func mark(_ rows: [RegisterTransaction], cleared: Bool) async throws {
        defer { reads.refresh("/transactions", "/accounts/\(id)") }
        for row in rows {
            own[row.id] = .now
            _ = try await client.write(ClearedMark.request(row.id, account: id, cleared: cleared))
        }
    }

    /// Leaves an older split entry as recorded.
    public func keep(_ entry: OlderSplitEntries.Entry) async throws {
        _ = try await client.write(entry.keep(account: id))
        let day = entry.date.map { ", \(session.values.day($0))" } ?? ""
        kept = "Kept \(entry.name)\(day): it stays as recorded."
        reads.refresh("/merges", "/transactions", "/accounts/\(id)")
    }
}
