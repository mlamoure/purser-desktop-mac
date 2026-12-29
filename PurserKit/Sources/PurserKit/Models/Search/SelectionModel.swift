import Foundation
import Observation

/// The rows a link names, in its order, and what became of them.
@MainActor @Observable public final class SelectionModel {
    /// Follows rows that were replaced since.
    public private(set) var selection: TransactionSelection
    /// Nil until they are read.
    public private(set) var rows: [RegisterTransaction]?
    public private(set) var problem: ErrorWords?

    public let accounts: RowAccounts
    public let asker: CategoryAsker
    @ObservationIgnored public let changes: RowChanges
    @ObservationIgnored public let editors: AccountEditors

    /// There are other rows, or they are written differently.
    @ObservationIgnored public var onRows: (() -> Void)?
    @ObservationIgnored public var onTotals: (() -> Void)?

    @ObservationIgnored private let reads: Reads
    @ObservationIgnored private let totaller: SelectionTotaller
    @ObservationIgnored private var parts: [[RegisterTransaction]?] = []
    @ObservationIgnored private var watches: [Watch] = []
    @ObservationIgnored private var isPaused = false

    /// Nil without a server, when there is no page to show.
    public init?(_ selection: TransactionSelection, session: AppSession) {
        guard let client = session.client, let reads = session.reads else { return nil }
        self.selection = selection
        self.reads = reads
        accounts = RowAccounts(session: session, reads: reads)
        asker = CategoryAsker(client: client, reads: reads)
        changes = RowChanges(session: session, client: client, reads: reads, accounts: accounts)
        editors = AccountEditors(
            accounts: accounts, changes: changes, client: client, reads: reads)
        totaller = SelectionTotaller(client: client)
    }

    /// Reads the page, once.
    public func start() {
        totaller.onChange = { [weak self] in self?.onTotals?() }
        accounts.onChange = { [weak self] _ in self?.onRows?() }
        accounts.start()
        asker.start()
        read()
    }

    private func read() {
        let requests = selection.requests
        parts = Array(repeating: nil, count: requests.count)
        if requests.isEmpty { rows = [] }
        watches = requests.enumerated().map { index, request in
            let watch = reads.watch(request, as: [RegisterTransaction].self) { [weak self] in
                self?.take($0, at: index)
            }
            if isPaused { watch.pause() }
            return watch
        }
    }

    private func take(_ result: Result<[RegisterTransaction], PurserError>, at index: Int) {
        switch result {
        case .failure(let error): if rows == nil { problem = ErrorWords(error) }
        case .success(let read):
            parts[index] = read.map(\.acrossAccounts)
            let known = parts.compactMap(\.self)
            guard known.count == parts.count else { return }
            problem = nil
            // Two old ids can lead to one row.
            var seen = Set<String>()
            let new = known.joined().filter { seen.insert($0.id).inserted }
            guard new != rows else { return }
            rows = new
            onRows?()
            totaller.again()
        }
    }

    public func pause() {
        isPaused = true
        for watch in watches { watch.pause() }
        accounts.pause()
        editors.pause()
        asker.pause()
    }

    public func resume() {
        isPaused = false
        for watch in watches { watch.resume() }
        accounts.resume()
        editors.resume()
        asker.resume()
    }

    public func tryAgain() {
        problem = nil
        read()
    }

    /// Rows were replaced by new ones: the page goes on with those.
    public func follow(_ replaced: [String: String]) {
        let new = selection.following(replaced)
        guard new != selection else { return }
        selection = new
        read()
    }

    public var totals: SelectionTotaller.State { totaller.state }
    public func select(_ picked: SelectionTotals.Picked) { totaller.show(picked, query: []) }
}
