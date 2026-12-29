import AppKit
import PurserKit

/// The Help menu's commands and About Purser, which work whether or not there is a server.
@MainActor
enum HelpCommands {
    static func canPerform(_ command: CommandID) -> Bool {
        switch command {
        case .about, .help, .keyboardShortcuts, .copyLogs, .reportProblem: true
        case .whatsNew: ReleaseNotes.current != nil
        default: false
        }
    }

    /// Why a command of the Purser or the Help menu is dimmed.
    static func reason(_ command: CommandID, isSignedIn: Bool) -> String? {
        switch command {
        case .whatsNew where ReleaseNotes.current == nil:
            "This version of Purser has no release notes."
        case .checkForUpdates: "This version of Purser does not look for updates."
        case .settings where !isSignedIn, .signOut where !isSignedIn:
            "Purser is not signed in to a server."
        default: nil
        }
    }

    /// Whether it was one of these commands.
    static func perform(_ command: CommandID, _ session: AppSession) -> Bool {
        switch command {
        case .about: AboutView.show(session)
        case .help: NSApp.showHelp(nil)
        case .keyboardShortcuts: ShortcutsWindow.show()
        case .whatsNew: if let notes = ReleaseNotes.current { WhatsNewView.show(notes) }
        case .copyLogs: Task { await LogCopy.copy(session) }
        case .reportProblem: ReportProblemView.show(session)
        default: return false
        }
        return true
    }
}
