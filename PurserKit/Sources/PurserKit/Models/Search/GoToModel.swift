import Foundation
import Observation
import PurserAPI

/// Somewhere Go To… can go.
public struct GoToPlace: Hashable, Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable {
        case account, page, holding, payee
        /// Not a place of its own: the typed text, searched for in every account.
        case search

        /// What the list says beside the name.
        public var title: String {
            switch self {
            case .account: "Account"
            case .page: "Page"
            case .holding: "Holding"
            case .payee: "Payee"
            case .search: "Search"
            }
        }
    }

    public let kind: Kind
    public let name: String
    /// `Closed`, `Hidden`, or the account a holding is in.
    public let detail: String?
    public let route: Route

    public var id: Route { route }

    /// As VoiceOver reads it: the name, the kind, the rest.
    public var spoken: String {
        kind == .search
            ? name : [name, kind.title, detail].compactMap(\.self).joined(separator: ", ")
    }

    init(_ kind: Kind, _ name: String, _ detail: String? = nil, _ route: Route) {
        self.kind = kind
        self.name = name
        self.detail = detail
        self.route = route
    }

    static let pages = Route.pages.map { GoToPlace(.page, $0.title, nil, $0) }

    static func payee(_ name: String) -> GoToPlace {
        GoToPlace(.payee, name, nil, .transactionsMatching(TransactionFilters(payee: name)))
    }

    static func search(_ text: String) -> GoToPlace {
        GoToPlace(
            .search, "Search every account for “\(text)”", nil,
            .transactionsMatching(TransactionFilters(rows: RegisterFilters(search: text))))
    }
}

/// Which places a typed text means, the best first.
enum GoToRanking {
    /// How well a name answers the text: smaller is better, nil is not at all. Case, accents and
    /// punctuation do not count.
    static func rank(_ name: String, for typed: String) -> Int? {
        let (name, typed) = (plain(name), plain(typed))
        guard !typed.isEmpty else { return nil }
        if name == typed { return 0 }
        if name.hasPrefix(typed) { return 1 }
        if name.contains(" \(typed)") { return 2 }
        let words = name.split(separator: " ")
        // Each typed word begins one of the name's: "ev ch" is Everyday Checking.
        if typed.split(separator: " ").allSatisfy({ part in words.contains { $0.hasPrefix(part) } })
        {
            return 3
        }
        return name.contains(typed) ? 4 : nil
    }

    private static func plain(_ text: String) -> String {
        let folded = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        // "Bills & income" is found by "bills income", "BRK.B" by "brkb".
        let kept = folded.unicodeScalars.compactMap { scalar -> Character? in
            if CharacterSet.alphanumerics.contains(scalar) { return Character(scalar) }
            return CharacterSet.whitespaces.contains(scalar) || scalar == "-" ? " " : nil
        }
        return String(kept).split(separator: " ").joined(separator: " ")
    }

    /// The places that answer `typed`. Equal ones keep the order they are given in.
    static func best(of places: [GoToPlace], for typed: String) -> [GoToPlace] {
        places.enumerated().compactMap { index, place in
            rank(place.name, for: typed).map { ($0, index, place) }
        }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }
}

/// Go To…: the accounts, pages, holdings and payees a text means. It opens on recent places.
@MainActor @Observable public final class GoToModel {
    /// What is typed.
    public var text = "" { didSet { if text != oldValue { typed() } } }
    public private(set) var places: [GoToPlace] = []
    /// The place Return opens.
    public private(set) var chosen: GoToPlace.ID?

    @ObservationIgnored private let reads: Reads
    @ObservationIgnored private let client: PurserClient
    @ObservationIgnored private let clock: any Clock<Duration>
    /// Routes the window showed, the latest first.
    @ObservationIgnored private let recent: [Route]
    @ObservationIgnored private var watches: [Watch] = []
    @ObservationIgnored private var accounts: [GoToPlace] = []
    @ObservationIgnored private var closed: [GoToPlace] = []
    @ObservationIgnored private var accountNames: [String: String] = [:]
    @ObservationIgnored private var listed: [Components.Schemas.HoldingOut] = []
    @ObservationIgnored private var payees: [GoToPlace] = []
    @ObservationIgnored private var asking: Task<Void, Never>?
    /// The person chose a place themselves since the text changed.
    @ObservationIgnored private var hasMoved = false
    /// The payees that answer the text were read, or could not be.
    @ObservationIgnored private var isAnswered = false

    /// How long typing rests before the server is asked for payees.
    static let pause = Duration.milliseconds(150)
    /// The most places shown at once, and the most payees among them.
    static let most = 50
    static let mostPayees = 8
    static let mostRecent = 10

    /// Nil while signed out.
    public convenience init?(session: AppSession, recent: [Route]) {
        self.init(session: session, recent: recent, clock: .continuous)
    }

    init?(session: AppSession, recent: [Route], clock: any Clock<Duration>) {
        guard let client = session.client, let reads = session.reads else { return nil }
        self.client = client
        self.reads = reads
        self.recent = recent
        self.clock = clock
        // The sidebar has these already, so the list is there at once.
        takeAccounts(session.accounts.map { ($0.id, $0.name, nil) })
    }

    isolated deinit { asking?.cancel() }

    public func start() {
        guard watches.isEmpty else { return }
        watches = [
            reads.watch(
                .get(
                    "/accounts", query: [("include_hidden", "true"), ("include_closed", "true")]),
                as: [Components.Schemas.AccountOut].self
            ) { [weak self] in
                guard let read = try? $0.get() else { return }
                self?.takeAccounts(
                    read.filter { !$0.isVirtual }.map { account in
                        (
                            account.id, account.name,
                            account.closedAt != nil
                                ? "Closed" : account.hiddenAt != nil ? "Hidden" : nil
                        )
                    })
            },
            reads.watch(.get("/holdings"), as: [Components.Schemas.HoldingOut].self) {
                [weak self] in
                guard let read = try? $0.get() else { return }
                self?.listed = read
                self?.show()
            },
        ]
    }

    private func takeAccounts(_ read: [(id: String, name: String, state: String?)]) {
        let all = read.map {
            GoToPlace(.account, $0.name, $0.state, .account($0.id, transaction: nil))
        }
        accounts = all.filter { $0.detail == nil }
        closed = all.filter { $0.detail != nil }
        accountNames = Dictionary(read.map { ($0.id, $0.name) }, uniquingKeysWith: { $1 })
        show()
    }

    private var holdings: [GoToPlace] {
        listed.map { holding in
            GoToPlace(
                .holding, holding.symbol, accountNames[holding.accountId],
                .holding(account: holding.accountId, symbol: holding.symbol))
        }
    }

    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: Typing

    private func typed() {
        asking?.cancel()
        asking = nil
        isAnswered = false
        let query = query
        if query.isEmpty {
            payees = []
        } else {
            asking = Task { [weak self, client, clock] in
                try? await clock.sleep(for: Self.pause)
                if Task.isCancelled { return }
                let found = await client.payees(query, limit: Self.mostPayees)
                // The answer to an earlier text says nothing about this one.
                guard !Task.isCancelled, let self, self.query == query else { return }
                payees = found.map { .payee($0) }
                isAnswered = true
                show()
            }
        }
        chosen = nil
        hasMoved = false
        show()
    }

    private func show() {
        let query = query
        if query.isEmpty {
            places = opening
        } else {
            var found = GoToRanking.best(
                // A closed account comes after everything that is as good.
                of: accounts + GoToPlace.pages + holdings + payees + closed, for: query)
            found = Array(found.prefix(Self.most))
            if found.isEmpty, isAnswered { found = [.search(query)] }
            places = found
        }
        // What the person moved to stays. Otherwise the best is chosen, also when it comes later.
        if !hasMoved || chosen.map({ id in places.contains { $0.id == id } }) != true {
            chosen = places.first?.id
        }
    }

    /// The recent places, or the pages where there are none yet.
    private var opening: [GoToPlace] {
        var seen = Set<GoToPlace.ID>()
        let recent = recent.compactMap(place).filter { seen.insert($0.id).inserted }
        return recent.isEmpty ? GoToPlace.pages : Array(recent.prefix(Self.mostRecent))
    }

    private func place(_ route: Route) -> GoToPlace? {
        switch route {
        case .account, .holding:
            let route = route.withoutRow
            return (accounts + closed + holdings).first { $0.route == route }
        case .transactionsMatching(let filters):
            if let payee = filters.payee, filters == TransactionFilters(payee: payee) {
                return .payee(payee)
            }
            return GoToPlace.pages.first { $0.route == .transactions }
        // Its rows go by their ids, so it has no name to be told by.
        case .selection: return nil
        default: return GoToPlace.pages.first { $0.route == route.sidebarRoute }
        }
    }

    // MARK: Choosing

    public func choose(_ id: GoToPlace.ID) {
        guard id != chosen, places.contains(where: { $0.id == id }) else { return }
        hasMoved = true
        chosen = id
    }

    /// The next or the previous place. It stops at both ends.
    public func move(_ step: Int) {
        guard !places.isEmpty else { return }
        hasMoved = true
        let now = places.firstIndex { $0.id == chosen } ?? 0
        chosen = places[min(max(now + step, 0), places.count - 1)].id
    }

    public var chosenPlace: GoToPlace? { places.first { $0.id == chosen } }
}

extension Route {
    /// An account's page without the row it was opened at.
    fileprivate var withoutRow: Route {
        if case .account(let id, _) = self { return .account(id, transaction: nil) }
        return self
    }
}

extension PurserClient {
    /// The payees a text may mean, the likeliest first. None when the server does not answer: a
    /// list that offers names is no place to say why.
    public func payees(_ typed: String, limit: Int = 8) async -> [String] {
        struct Answer: Decodable {
            struct Item: Decodable { let payee: String }
            let items: [Item]
        }
        let answer = try? await get(
            .get("/payees", query: [("q", typed), ("limit", "\(limit)")]), as: Answer.self)
        return (answer?.items ?? []).map(\.payee)
    }
}
