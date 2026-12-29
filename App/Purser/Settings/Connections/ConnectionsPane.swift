import AppKit
import PurserKit
import SwiftUI

/// A line of the outline: a connection, a bank under it, or an account at the bank.
struct FeedLine: Hashable, Identifiable, Sendable {
    enum Kind: Hashable, Sendable {
        case connection
        case bank(BankLogin)
        case account(FeedAccount)
    }

    let id: String
    let connection: FeedConnection
    let kind: Kind
    var lines: [FeedLine] = []

    init(_ connection: FeedConnection) {
        id = connection.id
        self.connection = connection
        kind = .connection
        lines = connection.banks.map { FeedLine($0, in: connection) }
    }

    private init(_ bank: BankLogin, in connection: FeedConnection) {
        let id = "\(connection.id)/\(bank.key)"
        self.id = id
        self.connection = connection
        kind = .bank(bank)
        lines = bank.accounts.enumerated().map { place, account in
            FeedLine(account, id: "\(id)/\(account.externalID ?? String(place))", in: connection)
        }
    }

    private init(_ account: FeedAccount, id: String, in connection: FeedConnection) {
        self.id = id
        self.connection = connection
        kind = .account(account)
    }

    /// Whether a link means this account: by the bank's id alone, or with the connection's before it.
    func isNamed(_ row: String) -> Bool {
        guard let id = account?.externalID else { return false }
        return row == id || row == "\(connection.id)/\(id)"
    }

    var account: FeedAccount? { if case .account(let account) = kind { account } else { nil } }
}

/// The Connections pane: the bank connections with their banks and accounts, and when they sync.
@Observable final class ConnectionsPane: PaneHandling {
    let model: ConnectionsModel
    let work = PaneWork()
    /// The selected line.
    var selection: FeedLine? { list.selected.row }

    @ObservationIgnored let session: AppSession
    @ObservationIgnored let list: PaneTable<FeedLine>
    var table: TableController<FeedLine> { list.table }
    /// The lines that were opened when they first came. One that a person folds stays folded.
    @ObservationIgnored private var opened: Set<[String]> = []
    @ObservationIgnored private var timeSave: Task<Void, Never>?
    /// The bank account whose Map form a link asked for, by the bank's id.
    @ObservationIgnored private var landing: String?

    static func make(_ session: AppSession) -> NSViewController {
        SettingsPaneController(session, width: 860, height: 640) {
            ConnectionsModel(session: session).map { ConnectionsPane($0, session) }
        } content: {
            ConnectionsView(pane: $0)
        }
    }

    init(_ model: ConnectionsModel, _ session: AppSession) {
        self.model = model
        self.session = session
        list = PaneTable(
            // A member's columns are fewer, and wider: each kind remembers its own.
            name: model.isAdministrator ? "settings.connections" : "settings.connections.member",
            label: "Connections", defaults: session.preferences, columns: Self.columns(model),
            children: { $0.lines }, words: ("connection", "connections"),
            empty: model.isAdministrator
                ? "No bank connected"
                : "No SimpleFIN connection yet. An administrator adds one here.")
        table.typeSelect = { Self.title($0) }
        table.spoken = { [columns = table.columns] line in
            // The row in one sentence: a stale date and a difference say so in words.
            columns.map { $0.cell(line).text }.filter { !$0.isEmpty }.joined(separator: ", ")
        }
        table.onOpen = { [weak self] in self?.map($0) }
        table.rowMenu = { [weak self] in self?.menu(for: $0) }
        work.follow {
            _ = (model.connections, model.hasRead)
        } fill: { [weak self] in
            self?.fill()
        }
    }

    func resume() { model.resume() }

    func pause() {
        model.pause()
        // A form that never came must not open over what the person does later.
        landing = nil
        if let window = work.window { session.sync?.forget(ObjectIdentifier(window)) }
    }

    // MARK: The outline

    func fill() {
        let lines = model.connections.map(FeedLine.init)
        // The banks can come after their connection.
        for line in lines where !line.connection.isRemoved {
            for path in [[line.id]] + line.lines.map({ [line.id, $0.id] })
            where opened.insert(path).inserted {
                table.openPaths.insert(path)
            }
        }
        if model.hasRead || !lines.isEmpty { list.show(lines) }
        arrive()
    }

    func land(on row: String) {
        landing = row
        arrive()
    }

    /// Selects the account a link is about, and opens its Map form while it waits for that.
    private func arrive() {
        guard let landing else { return }
        func find(_ lines: [FeedLine]) -> FeedLine? {
            lines.lazy.compactMap { line in
                line.isNamed(landing) ? line : find(line.lines)
            }.first
        }
        // The names come first; what an account can do is known with its details.
        guard let line = find(table.given), line.account?.hasDetails == true else { return }
        self.landing = nil
        table.select(line.id, scroll: true)
        map(line)
    }

    private static func title(_ line: FeedLine) -> String {
        switch line.kind {
        case .connection: line.connection.providerName
        case .bank(let bank): bank.title
        case .account(let account): account.name
        }
    }

    private static func columns(_ model: ConnectionsModel) -> [TableColumn<FeedLine>] {
        var name = TableColumn<FeedLine>("name", "Bank Account") { line in
            CellContent(
                title(line), secondary: line.account?.mask.map { "ending \($0)" })
        }
        name.width = 195
        var purser = TableColumn<FeedLine>("purser", "Purser Account") { line in
            let state: FeedState
            switch line.kind {
            case .connection: state = line.connection.state(model.values)
            case .bank(let bank): state = bank.state
            case .account(let account):
                if account.isIgnored { return CellContent("ignored", color: .secondaryLabelColor) }
                if account.isWaiting {
                    return CellContent("not in Purser yet", color: .readableOrange)
                }
                let name = model.name(of: account) ?? Values.missing
                return CellContent(name + (account.isClosed ? " (closed)" : ""))
            }
            return CellContent(
                state.words, color: state.tone == .good ? .secondaryLabelColor : state.color,
                help: state.words.isEmpty ? nil : state.words)
        }
        purser.width = 178
        var balance = TableColumn<FeedLine>("balance", "Bank Balance", kind: .amount) { line in
            guard let account = line.account, let balance = account.balance else {
                return CellContent()
            }
            return CellContent(
                model.values.money(balance, currency: account.currency), copyText: balance.string)
        }
        balance.width = 84
        // The web's "Compared with Purser".
        var compared = TableColumn<FeedLine>("compared", "Compared", kind: .amount) { line in
            guard let account = line.account, account.ledgerBalance != nil else {
                return CellContent()
            }
            guard let difference = account.difference else {
                return CellContent("matches", color: .secondaryLabelColor)
            }
            let money = model.values.money(difference, currency: account.currency)
            return CellContent(
                "\(money) off", color: .readableOrange, copyText: difference.string,
                help: account.basis?.help)
        }
        compared.width = 120
        var updated = TableColumn<FeedLine>("updated", "Updated") { line in
            switch line.kind {
            case .connection:
                let synced = line.connection.lastSynced
                return CellContent(
                    synced.map { model.values.time($0, now: .now) } ?? "never",
                    help: "Last synced \(model.values.timeAndAge(synced, now: .now))")
            case .bank: return CellContent()
            case .account(let account):
                guard let day = account.balanceDate else {
                    return CellContent("no date from the bank", color: .secondaryLabelColor)
                }
                return CellContent(
                    model.values.day(day) + (account.isStale ? " · stale" : ""),
                    color: account.isStale ? .readableOrange : nil,
                    help: "as of \(model.values.day(day)) (\(account.daysSinceBalance)d ago)")
            }
        }
        updated.width = 152
        return model.isAdministrator
            ? [name, purser, balance, compared, updated] : [name, purser, updated]
    }

    /// The commands on the row under the pointer, selected or not.
    private func menu(for lines: [FeedLine]) -> NSMenu? {
        guard let line = lines.first else { return nil }
        let menu = NSMenu()
        func add(_ title: String, _ isOn: Bool, _ act: @escaping () -> Void) {
            menu.addItem(PaneMenuItem(title, isOn: isOn, act: act))
        }
        add("Sync Now", canSync(line)) { [weak self] in self?.sync(line) }
        if model.isAdministrator, line.account != nil {
            add("Map…", canMap(line)) { [weak self] in self?.map(line) }
            add(ignoreTitle(line), canIgnore(line)) { [weak self] in self?.toggleIgnored(line) }
        }
        menu.addItem(.separator())
        for action in moreActions(line) { add(action.title, action.isOn, action.act) }
        if model.isAdministrator {
            menu.addItem(.separator())
            add("Remove Connection…", canRemove(line)) { [weak self] in self?.remove(line) }
        }
        return menu
    }

    // MARK: Commands

    /// What Sync Now is about: the line's connection, or the only one there is.
    private func target(_ line: FeedLine?) -> AccountSync.Target? {
        let live = model.connections.filter { !$0.isRemoved }
        let connection = line?.connection ?? (live.count == 1 ? live[0] : nil)
        guard let connection, !connection.isRemoved else { return nil }
        return .account("", connection: connection.id)
    }

    func canSync(_ line: FeedLine?) -> Bool {
        target(line).map { session.sync?.canStart($0) ?? false } ?? false
    }

    func sync(_ line: FeedLine?) {
        guard let target = target(line) else { return }
        work.say(nil)
        session.sync?.start(target, from: work.window.map(ObjectIdentifier.init))
    }

    func canPerform(_ command: CommandID) -> Bool {
        switch command {
        case .syncNow: canSync(selection)
        case .syncAllAccounts: session.sync?.canStart(.every) ?? false
        case .delete: canRemove(selection)
        default: false
        }
    }

    func commandStatus(_ command: CommandID) -> CommandStatus? {
        guard let sync = session.sync else { return nil }
        let asked: AccountSync.Target? =
            switch command {
            case .syncNow: target(selection)
            case .syncAllAccounts: .every
            default: nil
            }
        return asked.map {
            CommandStatus(
                reason: sync.limit($0, session.values), isRunning: sync.current == $0)
        }
    }

    func perform(_ command: CommandID) {
        switch command {
        case .syncNow: sync(selection)
        case .syncAllAccounts:
            work.say(nil)
            session.sync?.start(.every, from: work.window.map(ObjectIdentifier.init))
        case .delete: remove(selection)
        default: break
        }
    }

    var isSyncing: Bool { session.sync?.isSyncing ?? false }
    var syncLimit: String? { commandStatus(.syncNow)?.reason }

    /// How the last sync asked for here ended.
    var syncWords: String? {
        guard let window = work.window,
            let result = session.sync?.results[ObjectIdentifier(window)]
        else { return nil }
        // Asked for one connection, and not for an account it feeds: all its rows count.
        if case .entries(let entries, _) = result {
            return SyncResult.entries(entries, account: nil).words(session.values)
        }
        return result.words(session.values)
    }

    /// What that sync fetched again after an outage, or why it could not yet.
    var repairs: [GapRepair] {
        guard let window = work.window,
            case .entries(let entries, _) = session.sync?.results[ObjectIdentifier(window)]
        else { return [] }
        return entries.compactMap(\.repair)
    }

    // MARK: One bank account

    /// Not before the account's details are read: its form starts from them.
    func canMap(_ line: FeedLine?) -> Bool {
        guard let account = line?.account else { return false }
        return !work.isBusy && model.isAdministrator && account.hasDetails && account.isWaiting
            && !account.isAmbiguous && session.today != nil
    }

    func canIgnore(_ line: FeedLine?) -> Bool {
        guard let account = line?.account else { return false }
        return !work.isBusy && model.isAdministrator && (account.isWaiting || account.isIgnored)
    }

    func ignoreTitle(_ line: FeedLine?) -> String {
        line?.account?.isIgnored == true ? "Track Again" : "Ignore"
    }

    func map(_ line: FeedLine?) {
        guard canMap(line), let line, let account = line.account, let window = work.window,
            let mapping = model.mapping(account), let today = session.today
        else { return }
        MapSheet(mapping: mapping, today: today) { [model, work] mapping in
            try await work.commit { try await model.map(mapping, in: line.connection) }
        }
        .environment(\.values, session.values)
        .present(in: window)
    }

    func toggleIgnored(_ line: FeedLine?) {
        guard canIgnore(line), let line, let account = line.account else { return }
        work.run("The account could not be changed.") { [model] in
            try await model.setIgnored(!account.isIgnored, account, in: line.connection)
            return nil
        }
    }

    // MARK: A connection

    /// Plaid's links are removed in its own sheet, where Plaid is told too.
    func canRemove(_ line: FeedLine?) -> Bool {
        !work.isBusy && model.isAdministrator && line?.connection.isRemoved == false
            && line?.connection.provider == FeedProvider.simplefin.id
    }

    func add() {
        guard let window = work.window else { return }
        AddConnectionSheet { [model, work] token in
            try await work.commit { try await model.add(setupToken: token) }
            work.say("Connection added.")
        }
        .environment(\.values, session.values)
        .presentPrivately("Add a SimpleFIN Connection", in: window)
    }

    func remove(_ line: FeedLine?) {
        guard canRemove(line), let connection = line?.connection else { return }
        work.ask(
            "Remove this \(connection.providerName) connection?",
            detail: FeedWords.removal(model.accounts(fedBy: connection)),
            action: "Remove Connection"
        ) { [model, work] in
            work.run("The connection could not be removed.") {
                "Connection removed. " + (try await model.remove(connection))
            }
        }
    }

    /// What is seldom needed, in the ⋯ menu and on a right-click.
    func moreActions(_ line: FeedLine?) -> [(title: String, isOn: Bool, act: () -> Void)] {
        let live = (line?.connection).flatMap { $0.isRemoved ? nil : $0 }
        let canFetch = !work.isBusy && live?.canFetchRange == true
        var actions: [(title: String, isOn: Bool, act: () -> Void)] = [
            (
                "Fetch Older History", canFetch && live?.hasAllHistory == false,
                { [weak self] in self?.fetchOlder(live) }
            ),
            (
                "Re-fetch a Date Range…", canFetch && session.today != nil,
                { [weak self] in self?.fetchRange(live) }
            ),
        ]
        if model.isAdministrator {
            actions.append(
                (
                    "How Balances Are Compared…", live.map { !model.compared($0).isEmpty } ?? false,
                    { [weak self] in self?.compare(live) }
                ))
        }
        return actions
    }

    private func fetchOlder(_ connection: FeedConnection?) {
        guard let connection else { return }
        work.run("Older history could not be fetched.") { [model] in
            try await model.fetchOlder(connection)
        }
    }

    private func fetchRange(_ connection: FeedConnection?) {
        guard let connection, let window = work.window, let today = session.today else { return }
        RangeSheet(today: today, accounts: model.fetchTargets(connection)) {
            [model, work] start, end, accounts in
            var said: String?
            try await work.commit {
                said = try await model.fetch(
                    from: start, to: end, accounts: accounts, connection)
            }
            return said ?? ""
        }
        .environment(\.values, session.values)
        .present(in: window)
    }

    private func compare(_ connection: FeedConnection?) {
        guard let connection, let window = work.window else { return }
        BasisSheet(model: model, connection: connection.id, work: work)
            .environment(\.values, session.values)
            .present(in: window)
    }

    // MARK: Settings

    func save(_ schedule: SyncTimes) {
        timeSave?.cancel()
        guard schedule != model.config?.schedule else { return }
        work.apply("The sync schedule could not be saved.") { [model] in
            try await model.save(schedule)
        }
    }

    /// Saves a time once the person stops changing it: every arrow key is a change.
    func saveSoon(_ schedule: SyncTimes) {
        timeSave?.cancel()
        timeSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            if !Task.isCancelled { self?.save(schedule) }
        }
    }

    func save(staleDays typed: String) async throws -> String? {
        guard let days = Int(typed.trimmingCharacters(in: .whitespaces)),
            SyncTimes.staleDays.contains(days)
        else { return SyncTimes.staleProblem }
        try await work.commit { [model] in try await model.save(staleDays: days) }
        return nil
    }

    func showPlaid() {
        guard let window = work.window else { return }
        PlaidSheet(model: model, work: work).environment(\.values, session.values)
            .presentPrivately("Plaid", in: window)
    }
}
