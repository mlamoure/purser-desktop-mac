import AppKit
import PurserKit
import SwiftUI

/// The setup steps of the Connect window: what is typed in them, for as long as a step shows, and
/// what their buttons do. `SetupModel` knows the steps and never sees these secrets again.
@MainActor @Observable final class SetupScreen {
    let model: SetupModel
    var administrator = AdministratorDraft()
    /// SimpleFIN's setup token.
    var token = ""
    var isKeyStored = false
    private(set) var key: ShownSecret<EncryptionKey>?
    private(set) var isWorking = false
    private(set) var failure: ErrorWords?
    /// Counts the refusals, after each of which the keyboard goes back to the first empty field.
    private(set) var refusals = 0

    @ObservationIgnored let session: AppSession
    /// Goes on to the sign-in with the new account.
    @ObservationIgnored var signIn: () -> Void = {}
    @ObservationIgnored let place = PanePlace()
    @ObservationIgnored private var madeAccounts: SetupAccountsTable?
    @ObservationIgnored private var shownStep: SetupModel.Step?
    @ObservationIgnored private var isReadingKey = false
    @ObservationIgnored private var isVisible = false
    /// What the token's sheets need, which are those of Settings.
    @ObservationIgnored private(set) lazy var tokens = TokensPane(
        session: session, settings: ServerSettingsModel(session: session), place: place)

    init(session: AppSession) {
        self.session = session
        model = session.setup
    }

    private var window: NSWindow? { place.window }

    var accounts: SetupAccountsTable {
        if let madeAccounts { return madeAccounts }
        let table = SetupAccountsTable(
            session: session, map: { [weak self] in self?.map($0) },
            goOn: { [weak self] in
                guard let self, !isWorking else { return }
                model.goOn()
            })
        madeAccounts = table
        return table
    }

    // MARK: What the window tells it

    /// The step may be another one, or the window has come up on it again, or went.
    func update(isVisible: Bool) {
        self.isVisible = isVisible
        if !isVisible { forget() }
        if model.step != shownStep {
            shownStep = model.step
            forget()
            if model.step == .agent {
                tokens.settings.start()
                tokens.model.start()
            } else {
                tokens.settings.stop()
                tokens.model.stop()
            }
            if model.step == nil { madeAccounts = nil }
        }
        if isVisible, model.step == .key, key == nil { readKey() }
    }

    /// Nothing that was typed or shown stays: the step is over, or the person left it.
    private func forget() {
        forgetTyping()
        administrator = AdministratorDraft()
        token = ""
        key?.forget()
        key = nil
        isKeyStored = false
        failure = nil
    }

    /// Before they are dropped, so that ⌘Z does not bring one back.
    private func forgetTyping() {
        guard let window else { return }
        UndoableWrite.forgetTyping(
            of: [administrator.setupCode, administrator.password, token], in: window)
    }

    // MARK: What the buttons do

    func createAdministrator() {
        guard administrator.hint == nil else { return }
        let draft = administrator
        run { [self] in
            forgetTyping()
            administrator.forgetSecrets()
            let isNew = try await model.createAdministrator(draft)
            administrator = AdministratorDraft()
            if isNew { signIn() }
        }
    }

    func readKey() {
        guard !isReadingKey else { return }
        isReadingKey = true
        failure = nil
        Task {
            defer { isReadingKey = false }
            do {
                let value = try await model.readKey()
                // The window may have closed meanwhile.
                guard let value, model.step == .key, isVisible else { return }
                key = ShownSecret(value)
            } catch { refuse(error) }
        }
    }

    func confirmKey() {
        guard isKeyStored, key?.value != nil else { return }
        run { [model] in try await model.confirmKeyStored() }
    }

    func connectFeed() {
        let sent = token
        run { [self] in
            // Once it was taken it is of no more use.
            defer {
                if model.feed != .none {
                    forgetTyping()
                    token = ""
                }
            }
            try await model.connectFeed(setupToken: sent)
        }
    }

    func fetchFeed() { run { [model] in try await model.fetchFeed() } }

    func map(_ row: SetupAccount) {
        guard let window, window.attachedSheet == nil, row.canMap, let accounts = model.accounts,
            let mapping = accounts.mapping(row.account), let today = session.today
        else { return }
        MapSheet(mapping: mapping, today: today) { mapping in
            try await accounts.map(mapping, in: row.connection)
        }
        .environment(\.values, session.values)
        .present(in: window)
    }

    func importHistory() {
        model.hasImported = true
        ImportWindowController.show(session: session)
    }

    func createToken() { tokens.create(name: SetupWords.agentName) }

    private func run(_ work: @escaping () async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        failure = nil
        Task {
            defer { isWorking = false }
            do { try await work() } catch is CancellationError {} catch { refuse(error) }
        }
    }

    private func refuse(_ error: any Error) {
        let words = ErrorWords(error)
        failure = words
        refusals += 1
        AccessibilityNotification.Announcement(words.sentence).post()
    }
}

/// A bank account of the setup, with the connection it came by.
struct SetupAccount: Hashable, Identifiable, Sendable {
    let id: String
    let account: FeedAccount
    let connection: FeedConnection
    let bank: String
    /// The household's day is known, from which the account's form starts. The Mac's can be another.
    let hasToday: Bool

    /// As in Settings.
    var canMap: Bool {
        hasToday && account.isWaiting && account.hasDetails && !account.isAmbiguous
            && account.externalID != nil
    }
}

/// The accounts the bank brought, with Map… in the row of each one that waits.
@MainActor final class SetupAccountsTable {
    let list: PaneTable<SetupAccount>

    init(
        session: AppSession, map: @escaping (SetupAccount) -> Void, goOn: @escaping () -> Void
    ) {
        let values = session.values
        func status(_ row: SetupAccount) -> CellContent {
            if row.account.isIgnored { return CellContent("ignored", color: .secondaryLabelColor) }
            if row.account.isWaiting { return CellContent("unmapped", color: .readableOrange) }
            return CellContent(session.setup.accounts?.name(of: row.account) ?? Values.missing)
        }
        var name = TableColumn<SetupAccount>("name", "Bank Account") {
            CellContent($0.account.name, secondary: $0.bank)
        }
        name.width = 180
        var balance = TableColumn<SetupAccount>("balance", "Balance", kind: .amount) { row in
            CellContent(
                values.money(row.account.balance, currency: row.account.currency),
                copyText: row.account.balance?.string ?? "")
        }
        balance.width = 96
        var state = TableColumn<SetupAccount>("status", "Status", cell: status)
        state.width = 130
        state.leastWidth = 110
        var action = TableColumn<SetupAccount>("map", "Map", kind: .custom) { row in
            row.canMap ? CellContent(view: SetupMapButton(row, map)) : CellContent()
        }
        action.width = 72
        action.leastWidth = 72
        let columns = [name, balance, state, action]
        list = PaneTable(
            name: "setup.accounts", label: "Bank accounts", defaults: session.preferences,
            columns: columns, words: ("account", "accounts"), empty: SetupWords.noAccounts,
            linesPerRow: 2)
        list.table.spoken = {
            PaneTable<SetupAccount>.words(for: $0, in: Array(columns.dropLast()))
        }
        list.table.typeSelect = { $0.account.name }
        list.table.onOpen = { row in
            // Return is Continue in every step, also with an account selected.
            if let event = NSApp.currentEvent, event.type == .keyDown,
                !event.modifierFlags.contains(.command)
            {
                goOn()
            } else if row.canMap {
                map(row)
            } else {
                NSSound.beep()
            }
        }
        list.table.rowMenu = { rows in
            rows.first.map { row in
                let menu = NSMenu()
                menu.addItem(PaneMenuItem("Map…", isOn: row.canMap) { map(row) })
                return menu
            }
        }
    }

    /// Nil until they are read.
    static func rows(_ model: ConnectionsModel?, hasToday: Bool) -> [SetupAccount]? {
        guard let model, model.hasRead else { return nil }
        return model.connections.filter { !$0.isRemoved }.flatMap { connection in
            connection.banks.flatMap { bank in
                bank.accounts.enumerated().map { place, account in
                    SetupAccount(
                        id: "\(connection.id)/\(bank.key)/\(account.externalID ?? String(place))",
                        account: account, connection: connection, bank: bank.name,
                        hasToday: hasToday)
                }
            }
        }
    }
}

private final class SetupMapButton: NSButton {
    private let act: () -> Void

    init(_ row: SetupAccount, _ map: @escaping (SetupAccount) -> Void) {
        act = { map(row) }
        super.init(frame: .zero)
        title = "Map…"
        bezelStyle = .push
        controlSize = .small
        font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        (target, action) = (self, #selector(press))
        toolTip = "On the selected account, press ⌘Return"
        setAccessibilityLabel("Map \(row.account.name)…")
        setAccessibilityIdentifier("setup.map.\(row.account.externalID ?? "")")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    @objc private func press() { act() }
}
