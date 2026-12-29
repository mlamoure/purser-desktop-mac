import AppKit
import PurserKit
import SwiftUI

/// Settings › Users: who can sign in, and how. Only administrators have it.
@MainActor final class UsersPane {
    let session: AppSession
    let model: UsersModel
    let table: PaneTable<ListedUser>
    let place = PanePlace()
    var alerts = PaneAlerts()

    init(session: AppSession) {
        self.session = session
        model = UsersModel(session: session)
        table = PaneTable(
            name: "users", label: "Users", defaults: session.preferences,
            columns: Self.columns(session), words: ("user", "users"), empty: "No users yet.")
        table.table.exportName = "Users"
        table.table.typeSelect = { $0.email }
        table.table.spoken = { [session] in $0.spoken(session.values, now: .now) }
        table.table.statusText = { [session] in
            guard let user = $0.first else { return "" }
            return user.codeNote(session.values, now: .now) ?? user.linkNote ?? ""
        }
        table.table.rowMenu = { [weak self] in $0.first.flatMap { self?.menu(for: $0) } }
    }

    static func make(_ session: AppSession) -> NSViewController {
        let pane = UsersPane(session: session)
        return SettingsPaneController(
            place: pane.place, keyboard: pane.table.table.table,
            follow: { $0 ? pane.model.start() : pane.model.stop() },
            content: UsersPaneView(pane: pane))
    }

    // MARK: The table

    private static func columns(_ session: AppSession) -> [TableColumn<ListedUser>] {
        var email = TableColumn<ListedUser>("email", "Email", sortable: true) {
            CellContent($0.email)
        }
        email.width = 270
        var role = TableColumn<ListedUser>("role", "Role", sortable: true) {
            CellContent(session.values.choice(.userRole, $0.role))
        }
        role.width = 90
        var auth = TableColumn<ListedUser>("auth", "Auth") { user in
            let ways = user.ways(now: .now)
            return CellContent(
                ways.isEmpty ? "—" : ways.joined(separator: ", "),
                help: user.codeNote(session.values, now: .now) ?? user.linkNote)
        }
        auth.width = 170
        var created = TableColumn<ListedUser>("created", "Created", kind: .date, sortable: true) {
            CellContent(
                session.values.time($0.created), copyText: $0.created.formatted(.iso8601))
        }
        created.width = 172
        created.order = { $0.created.compare($1.created) }
        return [email, role, auth, created]
    }

    private func menu(for user: ListedUser) -> NSMenu? {
        let menu = NSMenu()
        for action in actions(for: user) {
            menu.addItem(
                PaneMenuItem(Self.title(action)) { [weak self] in self?.perform(action, on: user) })
        }
        return menu.items.isEmpty ? nil : menu
    }

    // MARK: What it does

    func actions(for user: ListedUser?) -> [ListedUser.Action] {
        user?.actions(me: session.person?.email) ?? []
    }

    static func title(_ action: ListedUser.Action) -> String {
        switch action {
        case .changePassword: "Change Password…"
        case .resetPassword: "Reset Password…"
        case .unlinkSignOn: "Unlink SSO…"
        }
    }

    func add() {
        guard let window = place.window else { return }
        AddUserSheet { [weak self] email, role in
            try await self?.add(email: email, role: role, in: window)
        }
        .environment(\.values, session.values)
        .present(AddUserSheet.title, in: window)
    }

    func add(email: String, role: ListedUser.Role, in window: NSWindow) async throws {
        // The sheet closes when this returns, and what follows is shown without it. Its button
        // would only add someone a second time who may be there already.
        do {
            guard let code = try await model.add(email: email, role: role) else { return }
            Task { showOnce(code, in: window) }
        } catch let lost as LostAnswer { Task { show(lost, in: window) } }
    }

    func perform(_ action: ListedUser.Action, on user: ListedUser) {
        guard let window = place.window else { return }
        switch action {
        case .changePassword:
            // One's own password is changed where one's own account is.
            SettingsRegistry.open("general", nil)
        case .resetPassword:
            ask(user.resetQuestion, in: window) { [weak self, model] in
                self?.showOnce(try await model.resetPassword(of: user), in: window)
            }
        case .unlinkSignOn:
            ask(user.unlinkQuestion, in: window) { [model] in
                try await model.unlinkSignOn(of: user)
            }
        }
    }

    private func ask(
        _ question: SettingsQuestion, in window: NSWindow,
        then work: @escaping () async throws -> Void
    ) {
        Task {
            guard await alerts.confirm(question, window) else { return }
            do { try await work() } catch is CancellationError {} catch {
                show(error, in: window)
            }
        }
    }

    private func show(_ error: any Error, in window: NSWindow) {
        // Also when the person went to another pane meanwhile.
        guard place.questionWindow === window else { return }
        alerts.show(error, (error as? LostAnswer)?.title, window)
    }

    /// The only time the code shows. The sheet holds it, and lets go of it when it closes.
    func showOnce(_ code: IssuedCode, in window: NSWindow) {
        // Also in another pane, but not once Settings was closed or the person signed out.
        guard place.questionWindow === window else { return }
        OneTimeCodeSheet(shown: ShownSecret(code))
            .environment(\.values, session.values)
            .presentPrivately("One-Time Code", in: window)
    }
}

struct UsersPaneView: View {
    let pane: UsersPane

    var body: some View {
        PaneScroll {
            VStack(alignment: .leading, spacing: 12) {
                PaneTableView(
                    table: pane.table, rows: pane.model.users, problem: nil, height: 300)
                if let problem = pane.model.problem {
                    ReadFailure(words: problem) {
                        pane.model.stop()
                        pane.model.start()
                    }
                }
                HStack {
                    let user = pane.table.selected.row
                    let actions = pane.actions(for: user)
                    let isMine = actions.contains(.changePassword)
                    PaneSign(
                        symbol: "plus", title: "Add a User…", id: "users.add", action: pane.add)
                    Spacer()
                    button(
                        isMine ? .changePassword : .resetPassword, user, actions,
                        id: "users.password")
                    button(.unlinkSignOn, user, actions, id: "users.unlink")
                }
            }
        }
    }

    private func button(
        _ action: ListedUser.Action, _ user: ListedUser?, _ actions: [ListedUser.Action],
        id: String
    ) -> some View {
        Button(UsersPane.title(action)) { if let user { pane.perform(action, on: user) } }
            .disabled(!actions.contains(action))
            .accessibilityIdentifier(id)
    }
}
