import PurserKit

/// What closing the window, or quitting the app, would lose.
struct ImportClosing {
    let title: String
    let detail: String
    let action: String
    let keep: String

    @MainActor init(_ flow: ImportFlow, quits: Bool = false) {
        self.init(
            isImporting: flow.isImporting, isLocked: flow.isLocked,
            lost: flow.lostName, quits: quits)
    }

    /// `lost` is the file whose import may still go in, though its answer never came.
    init(isImporting: Bool, isLocked: Bool, lost: String? = nil, quits: Bool = false) {
        let leave = quits ? "Quit" : "Close"
        if isImporting {
            title =
                quits
                ? "Quit while an import is running?"
                : "Close the window while the import is running?"
            detail =
                quits
                ? "Purser may still finish it, and you will not see what it did. Look at the "
                    + "accounts before you import this file again."
                : "The import goes on, and closing does not stop it. You will not see what it did."
            action = leave
            keep = quits ? "Cancel" : "Keep Open"
        } else if isLocked {
            title = "\(leave) before it is known whether the import went in?"
            detail =
                "The connection dropped during the import. Look at the accounts before you import "
                + "this file again."
            action = leave
            keep = quits ? "Cancel" : "Keep Open"
        } else if let lost {
            title = "\(leave) while the import may still go in?"
            detail = ImportReplacing.mayGoIn(lost)
            action = leave
            keep = quits ? "Cancel" : "Keep Open"
        } else {
            title = "\(leave) without importing?"
            detail = "Nothing has been imported yet. The choices you made here are not kept."
            action = "\(leave) Without Importing"
            keep = "Cancel"
        }
    }
}

/// What importing another file instead would lose.
struct ImportReplacing {
    let detail: String

    init(name: String, isLost: Bool) {
        detail =
            isLost
            ? Self.mayGoIn(name)
            : "Nothing of “\(name)” has been imported yet. The choices you made for it are not kept."
    }

    static func mayGoIn(_ name: String) -> String {
        "The connection dropped while “\(name)” was imported. It may still go in. Look at the "
            + "accounts before you import that file again."
    }
}
