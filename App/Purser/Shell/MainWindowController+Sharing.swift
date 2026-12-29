import AppKit

// Rows out of a main window, and files into it.

extension MainWindowController: RowSharing, NSUserInterfaceValidations {
    /// The table whose selection Share… takes: the one with the keyboard, or else the first on the
    /// page that has a selection.
    var sharedTable: (any TableHosting)? {
        guard let page, window?.attachedSheet == nil else { return nil }
        var view = window?.firstResponder as? NSView
        while let now = view, now !== page.view {
            if let table = now as? any TableHosting, table.isDescendant(of: page.view),
                table.choices?.canShare == true
            {
                return table
            }
            view = now.superview
        }
        return Self.sharingTable(in: page.view)
    }

    static func sharingTable(in view: NSView) -> (any TableHosting)? {
        if view.isHidden { return nil }
        if let table = view as? any TableHosting {
            return table.choices?.canShare == true ? table : nil
        }
        for part in view.subviews {
            if let found = sharingTable(in: part) { return found }
        }
        return nil
    }

    func shareSelection() {
        guard let request = sharedTable?.choices?.shareRequest else { return }
        share(request)
    }

    /// Share… in the menu of a row.
    func shareRows(_ item: NSMenuItem) {
        if let request = item.representedObject as? ShareRequest { share(request) }
    }

    private func share(_ request: ShareRequest) {
        guard let window, !reports.isBusy else { return NSSound.beep() }
        reports.share(request, values: { [session] in session.values }, in: window)
    }

    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        item.action != #selector(RowSharing.shareRows) || !reports.isBusy
    }
}

/// A file dropped on a main window opens the Import window with it, after signing in if nobody is.
extension MainWindowController: NSDraggingDestination {
    func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let takes =
            window?.attachedSheet == nil
            && ImportDrop.namedFile(on: sender.draggingPasteboard) != nil
        content.isDropTarget = takes
        return takes ? .copy : []
    }

    func draggingExited(_ sender: (any NSDraggingInfo)?) { content.isDropTarget = false }
    func draggingEnded(_ sender: any NSDraggingInfo) { content.isDropTarget = false }

    func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let url = ImportDrop.namedFile(on: sender.draggingPasteboard) else { return false }
        if session.stage == .signedIn, session.isOpen {
            ImportWindowController.open(url, session: session)
        } else {
            (NSApp.delegate as? AppDelegate)?.importOnceSignedIn(url)
        }
        return true
    }
}

/// The line around the page while a file that Import takes is held over the window.
final class DropHighlight: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.setStroke()
        let line = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 3, dy: 3), xRadius: 6, yRadius: 6)
        line.lineWidth = 3
        line.stroke()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
