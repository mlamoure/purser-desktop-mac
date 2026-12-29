import AppKit
import PurserKit

/// Sync Now, Sync All Accounts and New Account…, which work whatever page the window shows. The
/// window performs them; a page of its own that says which account is meant does it first.
@MainActor
struct AccountCommands {
    let session: AppSession
    /// It asks for the sync, so it gets the result.
    let window: NSWindow?
    let route: Route
    let go: (Route) -> Void

    private var id: ObjectIdentifier? { window.map(ObjectIdentifier.init) }

    /// The connection that Sync Now asks: that of the account the window shows.
    private var shown: AccountSync.Target? {
        guard let id = route.account else { return nil }
        return Self.target(session.account(id)?.connection, of: id)
    }

    static func target(_ connection: String?, of account: String) -> AccountSync.Target? {
        connection.map { .account(account, connection: $0) }
    }

    private func target(of command: CommandID) -> AccountSync.Target? {
        switch command {
        case .syncAllAccounts: .every
        case .syncNow: shown
        default: nil
        }
    }

    // MARK: Commands

    func canPerform(_ command: CommandID) -> Bool {
        if command == .newAccount { return mayWrite && window != nil && session.today != nil }
        return target(of: command).map(canSync) ?? false
    }

    func commandTitle(_ command: CommandID) -> String? {
        target(of: command).flatMap(title)
    }

    func commandStatus(_ command: CommandID) -> CommandStatus? {
        target(of: command).map(status)
    }

    func perform(_ command: CommandID) {
        if command == .newAccount { return newAccount() }
        if let target = target(of: command) { sync(target) }
    }

    private var mayWrite: Bool { session.client != nil && session.person?.canWrite == true }

    private func newAccount() {
        guard let window else { return }
        NewAccountSheet.present(session: session, in: window, open: go)
    }

    // MARK: Syncing

    // A page with a selected account asks the same with its own target.
    func canSync(_ target: AccountSync.Target) -> Bool {
        mayWrite && session.sync?.canStart(target) == true
    }

    func title(_ target: AccountSync.Target) -> String? {
        session.sync?.current == target ? "Syncing…" : nil
    }

    func status(_ target: AccountSync.Target) -> CommandStatus {
        CommandStatus(
            reason: session.sync?.limit(target, session.values),
            isRunning: session.sync?.current == target)
    }

    func sync(_ target: AccountSync.Target) {
        guard canSync(target) else { return }
        session.sync?.start(target, from: id)
    }

    // MARK: The result

    /// What the window's sync line says, and whether Connections has more.
    var line: (words: String, showsLink: Bool, isRunning: Bool)? {
        guard let id, let sync = session.sync else { return nil }
        if sync.isSyncing, sync.asker == id { return ("Syncing…", false, true) }
        guard let result = sync.results[id] else { return nil }
        let isAdministrator = session.person?.isAdministrator == true
        return (
            result.words(session.values), isAdministrator && result.concernsConnections, false
        )
    }

    /// Another page has nothing to do with the last sync's result.
    func leavePage() {
        if let id { session.sync?.clearResult(of: id) }
    }

    func closeWindow() {
        if let id { session.sync?.forget(id) }
    }
}
