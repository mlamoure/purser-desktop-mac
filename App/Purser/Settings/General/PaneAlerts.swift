import AppKit
import PurserKit

/// The alerts of a pane. A test puts its own answers here: a real one would show on the desktop.
@MainActor struct PaneAlerts {
    /// Asks before something that Return must not do.
    var confirm: (SettingsQuestion, NSWindow) async -> Bool = {
        await Alerts.confirm(
            $0.title, detail: $0.detail, action: $0.action, undoable: false, in: $1)
    }
    /// Says what went wrong, under a title of its own when there is one.
    var show: (any Error, String?, NSWindow) -> Void = { Alerts.show($0, title: $1, in: $2) }
}
