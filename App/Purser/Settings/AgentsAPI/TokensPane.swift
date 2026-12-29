import AppKit
import PurserKit
import SwiftUI

/// Agents & API › Tokens: what they may do and when they stop, never their values.
@MainActor final class TokensPane {
    let session: AppSession
    let settings: ServerSettingsModel
    let model: TokensModel
    let table: PaneTable<APIToken>
    private let place: PanePlace

    init(session: AppSession, settings: ServerSettingsModel, place: PanePlace) {
        self.session = session
        self.settings = settings
        self.place = place
        model = TokensModel(session: session)
        table = PaneTable(
            name: "tokens", label: "Tokens", defaults: session.preferences,
            columns: Self.columns(session),
            words: ("token", "tokens"),
            empty: TokenWords.none)
        table.onDelete = { [weak self] in self?.revoke($0) }
        table.table.typeSelect = { $0.name }
        table.table.rowMenu = { [weak self] tokens in
            tokens.first.map { token in
                let menu = NSMenu()
                menu.addItem(PaneMenuItem("Revoke…") { self?.revoke(token) })
                return menu
            }
        }
    }

    var isAdministrator: Bool { session.person?.isAdministrator == true }

    private static func columns(_ session: AppSession) -> [TableColumn<APIToken>] {
        func when(_ date: Date?, else words: String) -> CellContent {
            CellContent(
                date.map { session.values.time($0, now: Date()) } ?? words,
                copyText: date?.ISO8601Format() ?? "")
        }
        var name = TableColumn<APIToken>("name", "Name", sortable: true) { CellContent($0.name) }
        name.width = 160
        // Room for a scroll bar that is always there.
        name.leastWidth = 110
        var expires = TableColumn<APIToken>("expires", "Expires", kind: .date, sortable: true) {
            guard $0.isExpired(at: Date()) else { return when($0.expires, else: "—") }
            var cell = when($0.expires, else: "")
            cell.text = "expired \(cell.text)"
            cell.color = .readableRed
            cell.help = cell.text
            return cell
        }
        expires.width = 168
        var scopes = TableColumn<APIToken>("scopes", "Scopes", sortable: true) {
            CellContent($0.scopes.joined(separator: ", "))
        }
        scopes.width = 114
        scopes.leastWidth = 114
        var created = TableColumn<APIToken>("created", "Created", kind: .date, sortable: true) {
            when($0.created, else: "")
        }
        created.width = 130
        var used = TableColumn<APIToken>("last-used", "Last Used", kind: .date, sortable: true) {
            when($0.lastUsed, else: "never")
        }
        used.width = 130
        return [name, scopes, created, used, expires]
    }

    /// `name` is what the form starts with.
    func create(name: String = "") {
        guard let window = place.window else { return }
        let reads = session.reads
        NewTokenSheet(pane: self, name: name) { [weak self] value in
            self?.showOnce(value, of: reads, in: window)
        }
        .present("Create an API Token", in: window)
    }

    /// The only time the value shows. The sheet holds it, and lets go of it when it closes.
    /// `reads` are those of the sign-in it was made with.
    func showOnce(_ value: OneTimeToken, of reads: Reads?, in window: NSWindow) {
        // Signed out while the server made it: Settings no longer has this pane. The Connect window
        // still has it, for whoever signs in next.
        guard place.window === window, let reads, reads === session.reads else { return }
        OneTimeTokenSheet(shown: ShownToken(value), settings: settings).presentPrivately(
            "API Token", in: window)
    }

    func revoke(_ token: APIToken) {
        guard let window = place.window else { return }
        Task {
            guard
                await Alerts.confirm(
                    TokenWords.revoke(token.name), detail: TokenWords.revokeConsequence,
                    action: "Revoke", undoable: false, in: window)
            else { return }
            do { try await model.revoke(token) } catch {
                Alerts.show(error, title: TokenWords.revokeFailed, in: window)
            }
        }
    }
}

struct TokensView: View {
    let pane: TokensPane

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(TokenWords.help)
            if !pane.isAdministrator {
                Text(TokenWords.member).fixedSize(horizontal: false, vertical: true)
            }
            PaneTableView(
                table: pane.table, rows: pane.model.tokens, problem: pane.model.problem,
                height: 260)
            HStack {
                if pane.isAdministrator {
                    PaneSign(
                        symbol: "plus", title: "Create an API Token…", id: "tokens.create",
                        action: { pane.create() })
                }
                PaneSign(
                    symbol: "minus", title: "Revoke…", id: "tokens.revoke",
                    action: pane.table.deleteSelected
                )
                .disabled(pane.table.selected.row == nil)
                Spacer()
                Toggle(
                    "Show expired and revoked",
                    isOn: Binding {
                        pane.model.showsExpired
                    } set: {
                        pane.model.showExpired($0)
                    }
                )
                .accessibilityIdentifier("tokens.expired")
            }
        }
    }
}
