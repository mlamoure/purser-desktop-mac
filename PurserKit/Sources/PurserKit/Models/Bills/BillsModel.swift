import Foundation
import PurserAPI

/// Everything the Bills & income page reads and changes.
@MainActor public final class BillsModel {
    public typealias Account = Components.Schemas.AccountOut

    /// Called when `rows`, `suggestions` or `problem` is another one.
    public var onChange: () -> Void = {}
    /// Called with the rows that began to glow, or that stopped.
    public var onGlow: (_ rows: Set<BillsRow.ID>, _ isLit: Bool) -> Void = { _, _ in }

    public private(set) var status = ScheduleStatus.active
    public private(set) var rows: [BillsRow] = []
    /// How many suggestions wait on Needs attention.
    public private(set) var suggestions = 0
    /// Why there is no list, or why it is not the latest one.
    public private(set) var problem: PurserError?
    /// Whether the list for `status` is here.
    public private(set) var hasRead = false
    /// Whether that list and the accounts it is shown under are here.
    public var hasEverything: Bool { hasRead && !accounts.isEmpty }
    public private(set) var accounts: [Account] = []
    public private(set) var categories: [Account] = []

    /// Shows only the schedules whose row has this text in it.
    public var search = "" { didSet { if search != oldValue { changed() } } }

    public let values: Values
    private let client: PurserClient
    private let reads: Reads
    private var schedules: [Schedule] = []
    private var occurrences: [Schedule.ID: KnownOccurrences] = [:]
    private var watches: [Watch] = []
    private var list: Watch?
    private var opened: [Schedule.ID: Watch] = [:]
    private let glows = RowGlow<Schedule>()
    private let occurrenceGlows = RowGlow<Occurrence>()
    /// Schedules and occurrences whose glow began or ended while `rows` was not made yet.
    private var glowing: Set<String> = []
    private var isTaking = false

    public init(client: PurserClient, reads: Reads, values: Values) {
        self.client = client
        self.reads = reads
        self.values = values
        let everyAccount = APIRequest.get(
            "/accounts",
            query: [
                ("include_balances", "false"), ("include_hidden", "true"),
                ("include_closed", "true"),
            ])
        watches = [
            reads.watch(everyAccount, as: [Account].self) { [weak self] in
                self?.take($0) { $0.accounts = $1 }
            },
            reads.watch(.get("/categories"), as: [Account].self) { [weak self] in
                self?.take($0) { $0.categories = $1 }
            },
            reads.watch(.get("/suggestions/counts"), as: Suggestions.self) { [weak self] in
                // The page works without them.
                guard let self, let counts = try? $0.get() else { return }
                suggestions = counts.total
                changed()
            },
            reads.onChange { [weak self] notice in
                guard let self else { return }
                glows.expect(notice, in: schedules)
                occurrenceGlows.expect(notice, in: everyOccurrence)
            },
        ]
        glows.onChange = { [weak self] in self?.glow($0) }
        occurrenceGlows.onChange = { [weak self] in self?.glow($0) }
        watchList()
    }

    private struct Suggestions: Decodable, Sendable { let total: Int }

    // MARK: Reading

    public func show(_ status: ScheduleStatus) {
        guard status != self.status else { return }
        self.status = status
        schedules = []
        hasRead = false
        problem = nil
        glows.clear()
        occurrenceGlows.clear()
        watchList()
        changed()
    }

    private func watchList() {
        let asked = status
        list = reads.watch(status.request, as: [Schedule].self) { [weak self] in
            guard let self, asked == self.status else { return }
            take($0) { model, schedules in
                if model.hasRead {
                    model.glows.apply(old: model.schedules, new: schedules, notice: nil) {
                        // Entering one moves the next date, which shows in the row too.
                        $0 != $1
                    }
                }
                model.schedules = schedules
                model.hasRead = true
                let ids = Set(schedules.map(\.id))
                model.opened = model.opened.filter { ids.contains($0.key) }
                model.occurrences = model.occurrences.filter { ids.contains($0.key) }
            }
        }
    }

    private func take<T>(_ answer: Result<T, PurserError>, _ apply: (BillsModel, T) -> Void) {
        isTaking = true
        switch answer {
        case .success(let value):
            problem = nil
            apply(self, value)
        case .failure(let error): problem = error
        }
        changed()
    }

    /// Reads a schedule's occurrences for as long as its row is open.
    public func open(_ id: Schedule.ID) {
        guard opened[id] == nil else { return }
        opened[id] = reads.watch(.get("/schedules/\(id)"), as: ScheduleOccurrences.self) {
            [weak self] in
            guard let self else { return }
            isTaking = true
            switch $0 {
            case .success(let found):
                if case .known(let old) = occurrences[id] {
                    let others = everyOccurrence.filter { !old.live.contains($0) }
                    occurrenceGlows.apply(
                        old: others + old.live, new: others + found.live, notice: nil, differs: !=)
                }
                occurrences[id] = .known(found)
            case .failure(let error):
                // What was read before is still the best there is.
                if case .known = occurrences[id] { break }
                occurrences[id] = .failed(error)
            }
            changed()
        }
    }

    /// Whether the occurrences of a schedule were read, or could not be.
    public func hasOccurrences(of id: Schedule.ID) -> Bool {
        switch occurrences[id] ?? .loading {
        case .loading: false
        case .known, .failed: true
        }
    }

    public func close(_ id: Schedule.ID) {
        opened[id] = nil
        occurrences[id] = nil
        changed()
    }

    /// Reads the list again after it failed.
    public func tryAgain() { reads.refresh("/schedules", "/accounts") }

    private var everyOccurrence: [Occurrence] {
        occurrences.values.flatMap { known -> [Occurrence] in
            if case .known(let found) = known { found.live } else { [] }
        }
    }

    // MARK: Rows

    public var names: PathNames { PathNames(categories + accounts) }

    private func changed() {
        let make = BillsRows(names: names, values: values, occurrences: occurrences)
        rows = ScheduleGroup.list(schedules, accounts: accounts).compactMap { group in
            let found = search.isEmpty ? group : group.filter { matches(make.schedule($0)) }
            return found.rows.isEmpty ? nil : make.account(found)
        }
        onChange()
        isTaking = false
        if !glowing.isEmpty { glow([]) }
    }

    private func matches(_ row: BillsRow) -> Bool {
        let cells = row.cells
        let memo = row.schedule?.schedule.memo ?? ""
        return [cells.name, cells.category, cells.repeats, cells.amount, memo].contains {
            $0.localizedStandardContains(search)
        }
    }

    /// Why the table is empty. Nil while the list is on its way.
    public var emptyWords: String? {
        if let problem, !hasRead { return ErrorWords(problem).sentence }
        if !hasRead { return nil }
        return search.isEmpty
            ? status.emptyWords : "No scheduled transactions match “\(search)”."
    }

    private func glow(_ ids: Set<String>) {
        glowing.formUnion(ids)
        // A new row is on no line yet.
        if isTaking { return }
        var lit: Set<BillsRow.ID> = []
        var faded: Set<BillsRow.ID> = []
        func add(_ rows: [BillsRow]) {
            for row in rows {
                if let id = row.changes, glowing.contains(id) {
                    let isLit = glows.state(of: id) != nil || occurrenceGlows.state(of: id) != nil
                    if isLit { lit.insert(row.id) } else { faded.insert(row.id) }
                }
                add(row.children ?? [])
            }
        }
        add(rows)
        glowing = []
        if !lit.isEmpty { onGlow(lit, true) }
        if !faded.isEmpty { onGlow(faded, false) }
    }

    /// While a row glows with a change: the agent that made it, and what the row said before.
    public func change(on row: BillsRow) -> String? {
        let make = BillsRows(names: names, values: values, occurrences: [:])
        let agent: String?
        let before: BillsRow?
        switch row.kind {
        case .schedule(var schedule):
            guard let glow = glows.state(of: schedule.schedule.id) else { return nil }
            agent = glow.agentName
            before = glow.previous.map {
                schedule.schedule = $0
                return make.schedule(schedule)
            }
        case .occurrence(let occurrence, let schedule):
            guard let glow = occurrenceGlows.state(of: occurrence.id) else { return nil }
            agent = glow.agentName
            before = glow.previous.map { make.occurrence($0, of: schedule) }
        default: return nil
        }
        let columns: [KeyPath<BillsRow.Cells, String>] = [
            \.name, \.category, \.repeats, \.amount, \.nextDue, \.status,
        ]
        let was = columns.compactMap { column -> String? in
            guard let old = before?.cells[keyPath: column], old != row.cells[keyPath: column],
                !old.isEmpty
            else { return nil }
            return old
        }
        let words = [agent, was.isEmpty ? nil : "was " + was.joined(separator: ", ")]
            .compactMap(\.self)
        return words.isEmpty ? nil : words.joined(separator: " · ")
    }

    // MARK: Changing

    public enum Step: String, Sendable { case pause, resume, end }

    public func change(_ schedule: Schedule, _ step: Step) async throws {
        try await send(APIRequest(method: "POST", path: "/schedules/\(schedule.id)/\(step)"))
    }

    /// Looks for repeating payees; what it came to, in words.
    public func detect() async throws -> String {
        let answer = try await client.write(APIRequest(method: "POST", path: "/schedules/detect"))
        refresh()
        struct Found: Decodable { let created, refreshed: Int }
        let found = try answer.decode(Found.self)
        return values.detected(created: found.created, refreshed: found.refreshed)
    }

    /// Enters the occurrence. True when it stays expected, because its proposed match has to be
    /// reviewed first.
    public func enter(_ occurrence: Occurrence) async throws -> Bool {
        let answer = try await client.write(
            APIRequest(method: "POST", path: "/expected/\(occurrence.id)/enter"))
        refresh()
        struct Entered: Decodable { let status: String }
        return try answer.decode(Entered.self).status == "expected"
    }

    public func skip(_ occurrence: Occurrence) async throws {
        try await send(APIRequest(method: "POST", path: "/expected/\(occurrence.id)/skip"))
    }

    /// Takes the person's own amount and date away again.
    public func reset(_ occurrence: Occurrence) async throws {
        try await send(
            APIRequest(method: "POST", path: "/transactions/\(occurrence.id)/reset-instance"))
    }

    /// Sends one of the forms' requests.
    @discardableResult
    public func send(_ request: APIRequest) async throws -> APIAnswer {
        let answer = try await client.write(request)
        refresh()
        return answer
    }

    /// Saves the form; the schedule's id.
    public func save(_ form: ScheduleForm) async throws -> Schedule.ID {
        struct Saved: Decodable { let id: String }
        return try await send(form.request).decode(Saved.self).id
    }

    private func refresh() {
        reads.refresh("/schedules", "/suggestions/counts")
        for id in opened.keys { reads.refresh("/schedules/\(id)") }
    }

    // MARK: Forms

    /// A new schedule starts on the first account listed that is open.
    public func newForm(today: LedgerDay, on account: String? = nil) -> ScheduleForm {
        let open = { (account: Account) in account.closedAt == nil && !account.isVirtual }
        let listed = rows.compactMap { row -> Account? in
            if case .account(let group) = row.kind { group.account } else { nil }
        }
        let chosen = accounts.first { $0.id == account && open($0) } ?? listed.first(where: open)
        return ScheduleForm(accounts: accounts, account: chosen?.path, today: today)
    }
}
