import AppKit

/// Performs commands: a view, a page, a window or the app. A command goes to the first one that can
/// perform it, from the first responder outwards, and is dimmed when none can.
@MainActor protocol CommandHandling: AnyObject {
    func canPerform(_ command: CommandID) -> Bool
    /// The menu's title while this performs the command, where that is not the table's: "Show
    /// Sidebar". Also asked while the command is dimmed.
    func commandTitle(_ command: CommandID) -> String?
    /// How the command stands, where its title and whether it is dimmed do not say it all.
    func commandStatus(_ command: CommandID) -> CommandStatus?
    func perform(_ command: CommandID)
}

extension CommandHandling {
    func commandTitle(_ command: CommandID) -> String? { nil }
    func commandStatus(_ command: CommandID) -> CommandStatus? { nil }
}

struct CommandStatus: Equatable {
    /// Why it is dimmed. The help tag of its button and its menu item.
    var reason: String?
    /// It was started and is not done yet: its button shows that.
    var isRunning = false
}

/// Says that a command is a choice that is on, which its menu item shows with a check mark.
@MainActor protocol CommandChecking: CommandHandling {
    func isOn(_ command: CommandID) -> Bool
}

/// Takes commands from the menu bar and the toolbar to whoever performs them.
@MainActor
final class CommandCenter: NSObject, NSMenuItemValidation {
    static let shared = CommandCenter()

    /// The last to be asked: the application delegate.
    weak var app: (any CommandHandling)?

    // MARK: Finding

    /// Whoever is asked, in order, when the keyboard is in `window`.
    func chain(from window: NSWindow?) -> [any CommandHandling] {
        var found: [any CommandHandling] = []
        var windows = [window]
        // A popover or a panel has the keyboard while its window stays in front. A sheet is a
        // task of its own: what is under it waits.
        if let main = NSApp?.mainWindow, main !== window, window?.sheetParent == nil {
            windows.append(main)
        }
        for window in windows.compactMap(\.self) {
            var responder: NSResponder? = window.firstResponder ?? window
            while let next = responder {
                if let handler = next as? any CommandHandling { found.append(handler) }
                responder = next.nextResponder
            }
        }
        if let app, !found.contains(where: { $0 === app }) { found.append(app) }
        return found
    }

    func canPerform(_ id: CommandID, from window: NSWindow?) -> Bool {
        if let text = text(for: id, in: window) { return text.selectedRange.length > 0 }
        return chain(from: window).contains { $0.canPerform(id) }
    }

    func perform(_ id: CommandID, from window: NSWindow?) {
        if let text = text(for: id, in: window) { return text.delete(nil) }
        chain(from: window).first { $0.canPerform(id) }?.perform(id)
    }

    func title(of id: CommandID, from window: NSWindow?) -> String {
        let chain = chain(from: window)
        let performer = chain.first { $0.canPerform(id) }
        return performer?.commandTitle(id)
            ?? chain.lazy.compactMap { $0.commandTitle(id) }.first
            ?? CommandTable.commands[id]?.title ?? ""
    }

    func status(of id: CommandID, from window: NSWindow?) -> CommandStatus {
        chain(from: window).lazy.compactMap { $0.commandStatus(id) }.first ?? CommandStatus()
    }

    private func isOn(_ id: CommandID, from window: NSWindow?) -> Bool {
        let performer = chain(from: window).first { $0.canPerform(id) }
        return (performer as? any CommandChecking)?.isOn(id) == true
    }

    /// While text is edited, Delete is about the text and never about the row behind it. With
    /// nothing selected it is dimmed, so ⌘⌫ reaches the text and deletes to the line's start.
    private func text(for id: CommandID, in window: NSWindow?) -> NSText? {
        guard id == .delete, let text = window?.firstResponder as? NSText, text.isEditable
        else { return nil }
        return text
    }

    // MARK: The menu bar

    @objc func performCommand(_ sender: Any?) {
        guard let item = sender as? NSMenuItem, let id = Self.command(of: item) else { return }
        perform(id, from: NSApp.keyWindow)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let id = Self.command(of: item) else { return true }
        let window = NSApp?.keyWindow
        item.title = title(of: id, from: window)
        item.state = isOn(id, from: window) ? .on : .off
        item.toolTip = status(of: id, from: window).reason
        return canPerform(id, from: window)
    }

    private static func command(of item: NSMenuItem) -> CommandID? {
        item.identifier.flatMap { CommandID(rawValue: $0.rawValue) }
    }

    /// An item for a menu that opens somewhere else, a context menu for example.
    static func menuItem(_ id: CommandID) -> NSMenuItem {
        let command = CommandTable.commands[id]
        let item = NSMenuItem(
            title: command?.title ?? id.rawValue, action: #selector(performCommand),
            keyEquivalent: "")
        item.target = shared
        item.identifier = NSUserInterfaceItemIdentifier(id.rawValue)
        return item
    }
}
