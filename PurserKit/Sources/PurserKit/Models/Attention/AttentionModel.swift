import Foundation
import Observation
import PurserAPI

/// Needs attention without a window: its reads, what is open, what was decided, and what each
/// button sends. The server owns every rule (which types there are, what counts, which rows may be
/// linked); this shows and sends.
///
/// An item that was decided here stays in its place as one line, with Undo where the server can
/// take it back, until the page is left. So nothing moves under the person, and the next item
/// opens.
@MainActor @Observable public final class AttentionModel {
    public internal(set) var groups: [AttentionSection] = []
    /// The item that shows its comparison and its buttons.
    public private(set) var openID: String?
    public private(set) var level = AttentionLevel.all
    /// The account the list is narrowed to, by id.
    public private(set) var account: String?
    /// The one type the list is narrowed to, by its key.
    public private(set) var type: String?
    public private(set) var sort = AttentionSort.oldest
    /// Why the first check failed. What was read before a later failure still stands.
    public private(set) var failure: ErrorWords?
    /// With a limit: there is more than what it shows.
    public private(set) var leavesOut = false

    @ObservationIgnored let client: PurserClient
    @ObservationIgnored let reads: Reads
    @ObservationIgnored private let currentValues: @MainActor () -> Values
    @ObservationIgnored private let currentDay: @MainActor () -> LedgerDay?
    /// Only the first so many items that wait, beside those decided here, and only the reads that
    /// takes. Nil shows them all.
    @ObservationIgnored private let limit: Int?

    // What was read.
    var summary: AttentionSummary?
    var accounts: [Components.Schemas.AccountOut] = [] {
        didSet { currencies = Currencies(accounts) }
    }
    private(set) var currencies = Currencies()
    @ObservationIgnored var names = PathNames([(path: String, name: String)]())
    @ObservationIgnored private var categories: [Category] = []
    @ObservationIgnored var rows = Load<[Components.Schemas.UnmatchedOut]>.loading
    @ObservationIgnored var review = Load<Components.Schemas.ReviewSummary>.loading
    @ObservationIgnored var confirmed = Load<[Components.Schemas.RuleConfirmedOut]>.loading
    @ObservationIgnored var attached = Load<[Components.Schemas.AttachedAutomaticallyOut]>.loading
    @ObservationIgnored var connections =
        Load<[Components.Schemas.InventoryConnectionOut]>.loading
    @ObservationIgnored var rules = Load<[Components.Schemas.RuleOut]>.loading
    @ObservationIgnored var merges = Load<[Components.Schemas.SplitEntriesOut]>.loading
    @ObservationIgnored var portfolio = Load<Components.Schemas.PortfolioOut>.loading
    /// What Confirm Match would record, which a match shows once it is read.
    @ObservationIgnored var proposed = Load<[Components.Schemas.MatchOut]>.loading
    /// The suggestions by request: a kind is read in pages.
    @ObservationIgnored var cards: [CardPage: Load<[Suggestion]>] = [:]
    @ObservationIgnored var competitors: [String: Load<Competitor?>] = [:]
    @ObservationIgnored var evidence: [String: Load<JSONValue>] = [:]

    // What the person did.
    @ObservationIgnored var decided: [String: Decided] = [:]
    @ObservationIgnored var busy: Set<String> = []
    @ObservationIgnored var problems: [String: String] = [:]
    @ObservationIgnored var chosen: [String: [Int: Int]] = [:]
    @ObservationIgnored var reviewedApart: Set<String> = []
    @ObservationIgnored var statuses: [String: String] = [:]
    @ObservationIgnored var savedPrices: [String: String] = [:]

    /// The items of each type as they were last shown, so a decided one keeps its place.
    @ObservationIgnored private var order: [String: [String]] = [:]
    @ObservationIgnored private var pagesOf: [String: Int] = [:]
    @ObservationIgnored private var link: Link?
    @ObservationIgnored private var linkedType: String?
    @ObservationIgnored private var watches: [APIRequest: Watch] = [:]
    @ObservationIgnored private var isPaused = false
    /// The types arrive one by one, so the first item is known only once all are here. Until the
    /// person has done something, the first one there is stays open.
    @ObservationIgnored private var opensFirst = true
    @ObservationIgnored private var awaited: OpenItem?

    /// Which item is open, by its ID and its place in the list. The ID is nil when none is.
    public struct OpenItem: Codable, Equatable, Sendable {
        public var id: String?
        public var place: Int
    }

    enum Load<T: Sendable>: Sendable {
        case loading
        case failed(PurserError)
        case ready(T)

        var value: T? { if case .ready(let value) = self { value } else { nil } }
    }

    struct CardPage: Hashable, Sendable {
        let kind: String
        let page: Int
        static let size = 25
    }

    private struct Category: Decodable, Sendable {
        let path: String
        let name: String
    }

    private struct Link {
        let type: String
        let item: String?
    }

    public init(
        client: PurserClient, reads: Reads, limit: Int? = nil,
        values: @escaping @MainActor () -> Values, today: @escaping @MainActor () -> LedgerDay?
    ) {
        self.client = client
        self.reads = reads
        self.limit = limit
        currentValues = values
        currentDay = today
        startReading()
    }

    /// Nil without a server.
    public convenience init?(session: AppSession, limit: Int? = nil) {
        guard let client = session.client, let reads = session.reads else { return nil }
        self.init(
            client: client, reads: reads, limit: limit,
            values: { [weak session] in
                session?.values
                    ?? Values(locale: .autoupdatingCurrent, timeZone: .autoupdatingCurrent)
            }, today: { [weak session] in session?.today })
    }

    public var values: Values { currentValues() }
    public var today: LedgerDay? { currentDay() }

    func words() -> AttentionWords { words(on: nil) }

    // MARK: What the page shows

    /// The first check has not been answered yet.
    public var isChecking: Bool { summary == nil && failure == nil }

    /// The server has said how many there are.
    public var isCounted: Bool { summary != nil }

    /// The accounts the list can be narrowed to.
    public var accountChoices: [(id: String, name: String)] {
        accounts.filter { $0.closedAt == nil }.map { ($0.id, $0.name) }
    }

    /// The types the level has something of, and the chosen one: each with the number its
    /// heading has.
    public var typeChoices: [(id: String, title: String, count: Int)] {
        (summary?.types ?? []).filter {
            ($0.count > 0 || $0.key == type) && isAtLevel($0)
        }.map { ($0.key, $0.title, $0.count) }
    }

    private func isAtLevel(_ type: AttentionSummary.Entry) -> Bool {
        level == .all || AttentionLevel(server: type.level) == level
    }

    /// Every item shown, in order.
    public var items: [AttentionItem] { groups.flatMap(\.items) }
    public var open: AttentionItem? { openID.flatMap(item) }
    public func item(_ id: String) -> AttentionItem? { items.first { $0.id == id } }

    /// How many there are at a level, as the server counts them.
    public func count(_ level: AttentionLevel) -> Int {
        guard let summary else { return 0 }
        if level == .all || level == .attention { return summary.counted }
        return summary.levels.filter { AttentionLevel(server: $0.key) == level }
            .reduce(0) { $0 + $1.count }
    }

    /// Above the types when nothing counts, or in the page's middle when there is nothing at all.
    public var clearLine: String? {
        guard type == nil, level == .all || level == .attention else { return nil }
        return summary.flatMap(AttentionWords.clear)
    }

    // MARK: For the window to restore

    /// Nil while the items are read for the first time and there is nothing to say.
    public var openItem: OpenItem? {
        if let awaited { return awaited }
        guard !groups.isEmpty, !groups.contains(where: \.isReading) else { return nil }
        return OpenItem(id: openID, place: items.firstIndex { $0.id == openID } ?? 0)
    }

    /// Opens it once it is read. Where it is gone, what is in its place now opens.
    public func restore(open item: OpenItem) {
        awaited = item
        opensFirst = false
        if summary != nil { rebuild() }
    }

    /// Returns whether it is still to come.
    private func openAwaited() -> Bool {
        guard let item = awaited else { return false }
        let items = items
        if let id = item.id, !items.contains(where: { $0.id == id }) {
            if groups.isEmpty || groups.contains(where: \.isReading) {
                openID = nil
                return true
            }
            openID = items.isEmpty ? nil : items[min(item.place, items.count - 1)].id
        } else {
            openID = item.id
        }
        awaited = nil
        return true
    }

    // MARK: What the person chooses

    public func open(_ id: String?) {
        awaited = nil
        guard id != openID else { return }
        openID = id
        link = nil
        opensFirst = false
    }

    public func show(_ level: AttentionLevel) {
        guard level != self.level else { return }
        self.level = level
        linkedType = nil
        // Another level may not have the type.
        type = nil
        rebuild()
    }

    /// Narrows the list to one type, or shows every type again.
    public func filter(type: String?) {
        guard type != self.type else { return }
        self.type = type
        opensFirst = true
        followReads()
        rebuild()
    }

    /// Narrows the list. What was decided leaves it, as when the page is left.
    public func filter(account: String?) {
        guard account != self.account else { return }
        self.account = account
        opensFirst = true
        awaited = nil
        forgetDecisions()
        order = [:]
        cards = [:]
        summary = nil
        confirmed = .loading
        attached = .loading
        merges = .loading
        startReading()
    }

    public func sort(_ sort: AttentionSort) {
        guard sort != self.sort else { return }
        self.sort = sort
        order = [:]
        cards = [:]
        followReads()
        rebuild()
    }

    /// Opens a type's first item, or one item of it by any id the server knows it by.
    public func show(type: String, item: String?) {
        link = Link(type: type, item: item)
        awaited = nil
        level = .all
        self.type = nil
        rebuild()
    }

    /// Reads another hundred of a type with more.
    public func showMore(_ type: String) {
        for kind in summary?.type(type)?.kinds ?? [] { pagesOf[kind.kind, default: 4] += 4 }
        followReads()
        rebuild()
    }

    /// Asks again for what could not be read.
    public func tryAgain() {
        failure = nil
        for request in watches.keys { reads.refresh(request.path) }
        rebuild()
    }

    /// While nobody looks at the page it reads nothing.
    public func pause() {
        isPaused = true
        for watch in watches.values { watch.pause() }
    }

    public func resume() {
        isPaused = false
        for watch in watches.values { watch.resume() }
    }

    /// The page is left: what was decided goes.
    public func forgetDecisions() {
        decided = [:]
        statuses = [:]
        savedPrices = [:]
        problems = [:]
    }

    /// Opens the next item that waits, unless the person went to another one meanwhile.
    func advance(from id: String) {
        guard openID == id else { return }
        let items = items
        guard let here = items.firstIndex(where: { $0.id == id }) else { return }
        let waits: (AttentionItem) -> Bool = { $0.status == nil && !$0.isBusy }
        if let next = items[(here + 1)...].first(where: waits)
            ?? items[..<here].last(where: waits)
        {
            openID = next.id
        }
    }

    // MARK: Reading

    private var narrowed: [(String, String)] { account.map { [("account", $0)] } ?? [] }

    private func startReading() {
        watches = [:]
        follow(.get("/attention/summary", query: narrowed), as: AttentionSummary.self) {
            [weak self] in
            guard let self else { return }
            switch $0 {
            case .success(let summary):
                self.summary = summary
                failure = nil
                followReads()
            case .failure(let error):
                if summary == nil { failure = ErrorWords(error) }
            }
        }
        // Closed and hidden accounts too: a rule or a row may be about one.
        follow(
            .get("/accounts", query: [("include_hidden", "true"), ("include_closed", "true")]),
            as: [Components.Schemas.AccountOut].self
        ) { [weak self] in
            guard let self, let accounts = try? $0.get() else { return }
            self.accounts = accounts
            takeNames()
        }
        follow(.get("/categories"), as: [Category].self) { [weak self] in
            guard let self, let categories = try? $0.get() else { return }
            self.categories = categories
            takeNames()
        }
    }

    private func takeNames() {
        names = PathNames(
            accounts.map { (path: $0.path, name: $0.name) }
                + categories.map { (path: $0.path, name: $0.name) })
    }

    /// Watches what the shown types need, and nothing more.
    private func followReads() {
        guard let summary else { return }
        var wanted: Set<APIRequest> = []
        for type in shownTypes(summary) {
            switch type.body {
            case .bills, .entries:
                wanted.insert(
                    keep(
                        .get("/matching/unmatched", query: [("direction", "expected")]), \.rows))
            case .review, .otherUncategorized:
                wanted.insert(keep(.get("/transactions/review-summary"), \.review))
            case .done:
                wanted.insert(
                    keep(.get("/matching/auto-confirmed", query: narrowed), \.confirmed))
                wanted.insert(
                    keep(
                        .get("/suggestions/attached-automatically", query: narrowed), \.attached))
            case .connections: wanted.insert(keep(.get("/connections/inventory"), \.connections))
            case .closedRules: wanted.insert(keep(.get("/rules"), \.rules))
            case .merges: wanted.insert(keep(.get("/merges", query: narrowed), \.merges))
            case .prices: wanted.insert(keep(.get("/holdings/portfolio"), \.portfolio))
            case .suggestions:
                for kind in type.kinds where Suggestion.kinds.contains(kind.kind) {
                    if kind.kind == "match" {
                        wanted.insert(keep(.get("/matching/proposed"), \.proposed))
                    }
                    for page in 0..<pages(of: kind) { wanted.insert(keepCards(kind.kind, page)) }
                }
            case .none: break
            }
        }
        for request in watches.keys
        where !wanted.contains(request) && !Self.always.contains(request.path) {
            watches[request] = nil
        }
    }

    private static let always: Set = ["/attention/summary", "/accounts", "/categories"]

    /// A kind that has gone to zero is still read: its last answer has a card in it.
    private func pages(of kind: AttentionSummary.Kind) -> Int {
        if limit != nil { return 1 }
        let needed = (kind.count + CardPage.size - 1) / CardPage.size
        return min(max(needed, 1), pagesOf[kind.kind, default: 4])
    }

    private func keepCards(_ kind: String, _ page: Int) -> APIRequest {
        let key = CardPage(kind: kind, page: page)
        let request = APIRequest.get(
            "/suggestions",
            query: [
                ("kind", kind), ("limit", "\(CardPage.size)"),
                ("offset", "\(page * CardPage.size)"), ("sort", sort.rawValue),
            ] + narrowed)
        // One page without its answer means that the type is still being read.
        if cards[key] == nil { cards[key] = .loading }
        follow(request, as: [Suggestion].self) { [weak self] in
            guard let self else { return }
            cards[key] = Self.taken($0, over: cards[key] ?? .loading)
            if kind == "match" { lookUpCompetitors() }
        }
        return request
    }

    private func keep<T: Decodable & Sendable>(
        _ request: APIRequest, _ place: ReferenceWritableKeyPath<AttentionModel, Load<T>>
    ) -> APIRequest {
        follow(request, as: T.self) { [weak self] in
            guard let self else { return }
            self[keyPath: place] = Self.taken($0, over: self[keyPath: place])
        }
        return request
    }

    /// A later failure leaves what was read before.
    static func taken<T>(_ result: Result<T, PurserError>, over old: Load<T>) -> Load<T> {
        switch result {
        case .success(let value): .ready(value)
        case .failure(let error): old.value == nil ? .failed(error) : old
        }
    }

    private func follow<T: Decodable & Sendable>(
        _ request: APIRequest, as type: T.Type,
        _ take: @escaping @MainActor (Result<T, PurserError>) -> Void
    ) {
        guard watches[request] == nil else { return }
        let watch = reads.watch(request, as: type) { [weak self] in
            take($0)
            // What one type brought says whether the next one is needed.
            if self?.limit != nil { self?.followReads() }
            self?.rebuild()
        }
        if isPaused { watch.pause() }
        watches[request] = watch
    }

    /// Reads again what a decision may have changed, here and in every window.
    func refresh() {
        for request in watches.keys where !Self.always.contains(request.path) {
            reads.refresh(request.path)
        }
        reads.refresh("/attention/summary", "/transactions", "/accounts", "/schedules")
    }

    // MARK: Building the list

    private func isShown(_ type: AttentionSummary.Entry) -> Bool {
        type.count > 0 || type.key == linkedType || type.key == self.type || hasDecided(type.key)
    }

    /// The types it reads and shows. With a limit those that are needed to reach it: the first ones,
    /// one after the other, because only its items say how many of a type wait.
    private func shownTypes(_ summary: AttentionSummary) -> [AttentionSummary.Entry] {
        let types = summary.types.filter(isShown)
        guard let limit else { return types }
        var waiting = 0
        return types.filter { type in
            if type.level == "done" { return false }
            if waiting >= limit { return hasDecided(type.key) }
            let body = body(of: type)
            waiting += body.isReading ? limit : body.items.count { !isDecided($0.id) }
            return true
        }
    }

    /// Cuts the groups down to the limit, without what acts on a whole type.
    private func cut(_ all: [AttentionSection], to limit: Int, of summary: AttentionSummary) {
        var room = limit
        leavesOut = summary.types.contains { type in
            type.count > 0 && type.level != "done" && !all.contains { $0.id == type.key }
        }
        groups = all.compactMap { group in
            var group = group
            group.items = group.items.filter { item in
                if item.status != nil { return true }
                room -= 1
                return room >= 0
            }
            if group.more > 0 || room < 0 { leavesOut = true }
            group.more = 0
            group.bulkCount = 0
            group.canDismissAll = false
            let hasNews = group.isReading || group.message?.canTryAgain == true
            return group.items.isEmpty && !hasNews ? nil : group
        }
    }

    private func hasDecided(_ type: String) -> Bool {
        if type == "stale_prices", !savedPrices.isEmpty { return true }
        return statuses[type] != nil || decided.values.contains { $0.item.type == type }
    }

    /// Makes the groups again from what was read and what was decided.
    public func rebuild() {
        guard let summary else {
            groups = []
            return
        }
        if let link, let type = summary.type(link.type), linkedType != type.key {
            linkedType = type.key
            followReads()
        }
        let before = items.map(\.id)
        let shown = shownTypes(summary).filter {
            isAtLevel($0) && (type == nil || $0.key == type)
        }.map(group)
        if let limit { cut(shown, to: limit, of: summary) } else { groups = shown }
        followLink(summary)
        keepOpen(before)
    }

    private func group(_ type: AttentionSummary.Entry) -> AttentionSection {
        var group = AttentionSection(
            id: type.key, title: type.title, help: type.help, count: type.count,
            level: AttentionLevel(server: type.level), isProblem: type.level == "problem")
        if type.key == "uncategorized", let summary {
            let days = values.count(summary.uncategorizedDays, "day", "days")
            group.detail = "\(type.counted) in the last \(days) · \(type.count) in all"
        }
        let body = body(of: type)
        group.items = placed(body.items, in: type.key)
        group.message = body.message
        if group.items.isEmpty, group.message == nil {
            group.message = .init(text: "Nothing here now.", canTryAgain: false)
        }
        group.isReading = body.isReading
        group.more = body.more
        group.bulkCount = type.has("match") ? smallMatches.count : 0
        if group.bulkCount < 2 { group.bulkCount = 0 }
        group.canDismissAll =
            type.count > 0 && AttentionWords.dismissAll(type.key, count: 1) != nil
        group.isBusy = busy.contains(type.key)
        group.status = statuses[type.key]
        group.problem = problems[type.key]
        return group
    }

    /// The items with their state here, and among them, where they were, those decided here that
    /// the server no longer lists.
    private func placed(_ read: [AttentionItem], in type: String) -> [AttentionItem] {
        let listed = Set(read.map(\.id))
        var items = read.map { item in
            guard let decision = decided[item.id], !decision.isReturning else {
                return state(of: item)
            }
            return shown(decision)
        }
        let old = order[type] ?? []
        for (index, id) in old.enumerated() where !listed.contains(id) {
            guard let decision = decided[id], decision.item.type == type else { continue }
            let before = Set(old[..<index])
            let at = items.lastIndex { before.contains($0.id) }.map { $0 + 1 } ?? 0
            items.insert(shown(decision), at: at)
        }
        order[type] = items.map(\.id)
        return items
    }

    private func state(of item: AttentionItem) -> AttentionItem {
        var item = item
        item.problem = problems[item.id]
        item.isBusy = busy.contains(item.id)
        return item
    }

    /// The linked item opens once it is there. A link to one that is gone opens its type.
    private func followLink(_ summary: AttentionSummary) {
        guard let link else { return }
        guard let group = groups.first(where: { $0.id == summary.type(link.type)?.key }) else {
            self.link = nil
            return
        }
        if let id = link.item, let item = group.items.first(where: { $0.links.contains(id) }) {
            openID = item.id
            opensFirst = false
            self.link = nil
        } else if !group.isReading {
            openID = group.items.first?.id
            opensFirst = false
            self.link = nil
        }
    }

    /// Something is open while there is something to open, unless the person closed it.
    private func keepOpen(_ before: [String]) {
        guard link == nil, !openAwaited() else { return }
        let items = items
        if opensFirst {
            openID = items.first { $0.status == nil }?.id
            opensFirst = groups.isEmpty || groups.contains { $0.isReading }
            return
        }
        guard let open = openID else {
            if before.isEmpty { openID = items.first { $0.status == nil }?.id }
            return
        }
        if items.contains(where: { $0.id == open }) { return }
        // It left the list: what took its place opens.
        let shown = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let at = before.firstIndex(of: open) ?? 0
        openID =
            before.dropFirst(at).first { shown[$0]?.status == nil && shown[$0] != nil }
            ?? before.prefix(at).last { shown[$0] != nil } ?? items.first?.id
    }
}
