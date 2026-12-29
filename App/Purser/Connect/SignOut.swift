import AppKit
import PurserKit

/// Purser › Sign Out.
@MainActor enum SignOut {
    /// Asks once, naming the server, and signs this Mac out. It does so also when the server
    /// cannot be reached, and then says that the device stays listed there.
    static func confirmAndSignOut(session: AppSession, from window: NSWindow?) {
        guard let server = session.connect.server?.hostLine else { return }
        let window = window ?? NSApp.mainWindow
        Task {
            guard await confirms(server, in: window) else { return }
            await signOut(session)
        }
    }

    static func signOut(_ session: AppSession) async {
        // The main windows close and the Connect window opens as soon as the sign-in is gone.
        if await !session.connect.signOut() {
            ConnectWindowController.showStillListed(session: session)
        }
    }

    private static func confirms(_ server: String, in window: NSWindow?) async -> Bool {
        if let window {
            return await Alerts.confirm(
                ConnectWords.signOut(server), detail: ConnectWords.signOutHelp,
                action: "Sign Out", undoable: true, in: window)
        }
        // No window is open to ask on.
        let alert = NSAlert()
        alert.messageText = ConnectWords.signOut(server)
        alert.informativeText = ConnectWords.signOutHelp
        alert.addButton(withTitle: "Sign Out")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
