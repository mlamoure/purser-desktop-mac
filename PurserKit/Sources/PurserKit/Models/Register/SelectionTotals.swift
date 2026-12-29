/// What a register's selection adds up to. The server counts and adds; the app only asks.
public struct SelectionTotals: Decodable, Hashable, Sendable {
    public struct Total: Decodable, Hashable, Sendable {
        public let currency: String
        public let total: Money
    }

    public let count: Int
    public let totals: [Total]
    /// Selected rows that were counted but not added.
    public let withoutAmount: Int

    enum CodingKeys: String, CodingKey {
        case count, totals
        case withoutAmount = "without_amount"
    }

    /// Why some rows are not in the total.
    public static let notAdded = "Void transactions and ones with no amount are not added."

    /// `-$418.20 · 2 not added`, each currency by itself.
    public func words(_ values: Values) -> String {
        var parts = totals.map { values.money($0.total, currency: $0.currency) }
        if withoutAmount > 0 { parts.append("\(withoutAmount.formatted()) not added") }
        return parts.joined(separator: " · ")
    }

    /// What is selected.
    public enum Picked: Hashable, Sendable {
        case rows(Set<String>)
        /// Everything the list's filters match, but these.
        case allExcept(Set<String>)

        public var isEmpty: Bool { self == .rows([]) }
    }

    /// `query` is the list's own, without order or page. Named rows need only its account.
    public static func request(_ picked: Picked, query: [(String, String)]) -> APIRequest {
        func list(_ ids: Set<String>) -> JSONValue { .array(ids.sorted().map { .string($0) }) }
        let (kept, body): ([(String, String)], JSONValue) =
            switch picked {
            case .rows(let ids):
                (query.filter { $0.0 == "account" }, ["transaction_ids": list(ids)])
            case .allExcept(let ids): (query, ids.isEmpty ? [:] : ["excluded_ids": list(ids)])
            }
        return APIRequest(
            method: "POST", path: "/transactions/selection/totals", query: kept, body: .json(body))
    }
}

/// Asks for the selection's total once the selection rests, one request at a time.
@MainActor public final class SelectionTotaller {
    public enum State: Hashable, Sendable {
        case none
        /// The first total is on its way.
        case adding
        case total(SelectionTotals)
        case failed(String)
    }

    public private(set) var state = State.none { didSet { if state != oldValue { onChange?() } } }
    public var onChange: (() -> Void)?

    private let client: PurserClient
    private let clock: any Clock<Duration>
    private var picked = SelectionTotals.Picked.rows([])
    private var query: [(String, String)] = []
    private var work: Task<Void, Never>?
    /// Something changed since the open request was sent.
    private var isBehind = false

    /// How long the selection has to rest.
    static let pause = Duration.milliseconds(150)

    public convenience init(client: PurserClient) { self.init(client: client, clock: .continuous) }

    init(client: PurserClient, clock: any Clock<Duration>) {
        self.client = client
        self.clock = clock
    }

    isolated deinit { work?.cancel() }

    public func show(_ picked: SelectionTotals.Picked, query: [(String, String)]) {
        let isSame = picked == self.picked && query.elementsEqual(self.query, by: ==)
        self.picked = picked
        self.query = query
        if isSame { return }
        if picked.isEmpty {
            work?.cancel()
            work = nil
            isBehind = false
            state = .none
            return
        }
        again()
    }

    /// The list changed under the same selection.
    public func again() {
        guard !picked.isEmpty else { return }
        isBehind = true
        guard work == nil else { return }
        if case .total = state {} else { state = .adding }
        work = Task { [weak self, clock] in
            while true {
                try? await clock.sleep(for: Self.pause)
                guard !Task.isCancelled, await self?.ask() == true else { return }
            }
        }
    }

    /// Asks once. True when it has to ask again.
    private func ask() async -> Bool {
        isBehind = false
        let asked = picked
        let answer: State
        do {
            answer = .total(
                try await client.get(
                    SelectionTotals.request(asked, query: query), as: SelectionTotals.self))
        } catch let error as PurserError {
            answer = .failed("Could not add up the selection: \(ErrorWords(error).sentence)")
        } catch {
            return false
        }
        if Task.isCancelled { return false }
        // A figure of another selection is never shown.
        if asked == picked { state = answer }
        if !isBehind { work = nil }
        return isBehind
    }
}
