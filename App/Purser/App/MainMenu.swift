import AppKit

/// Builds the menu bar from `CommandTable`.
@MainActor
enum MainMenu {
    /// Makes it the app's menu bar and tells the system which menus it fills itself.
    static func install() {
        let bar = make()
        NSApp.mainMenu = bar
        NSApp.servicesMenu = bar.descendant(titled: "Services")
        NSApp.windowsMenu = bar.descendant(titled: "Window")
        NSApp.helpMenu = bar.descendant(titled: "Help")
    }

    static func make() -> NSMenu {
        let bar = NSMenu()
        for (title, entries) in CommandTable.menus {
            let item = bar.addItem(withTitle: title, action: nil, keyEquivalent: "")
            item.submenu = menu(title, entries)
        }
        return bar
    }

    private static func menu(_ title: String, _ entries: [MenuEntry]) -> NSMenu {
        let menu = NSMenu(title: title)
        for entry in entries {
            switch entry {
            case .command(let command):
                let item = CommandCenter.menuItem(command.id)
                item.take(command.shortcut)
                menu.addItem(item)
            case .system(let title, let action, let shortcut, let tag):
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                item.take(shortcut)
                item.tag = tag
                menu.addItem(item)
            case .separator:
                menu.addItem(.separator())
            case .submenu(let id, let title, let entries):
                let item = SubmenuItem(title: title, action: nil, keyEquivalent: "")
                item.identifier = NSUserInterfaceItemIdentifier(id.rawValue)
                let submenu = CommandTable.liveSubmenus[id]?() ?? self.menu(title, entries)
                // A live menu is one object, and AppKit throws if it is in two places.
                submenu.supermenu?.items.first { $0.submenu === submenu }?.submenu = nil
                item.submenu = submenu
                menu.addItem(item)
            case .pageViews:
                menu.delegate = PageViewsMenu.shared
            case .services:
                let item = menu.addItem(withTitle: "Services", action: nil, keyEquivalent: "")
                item.submenu = NSMenu(title: "Services")
            }
        }
        return menu
    }
}

/// Dimmed while its submenu is empty: AppKit enables an item with a submenu whatever is in it.
private final class SubmenuItem: NSMenuItem {
    override var isEnabled: Bool {
        get {
            // One with a delegate says what it has when it opens.
            guard let submenu, submenu.delegate == nil else { return super.isEnabled }
            return !submenu.items.isEmpty && super.isEnabled
        }
        set { super.isEnabled = newValue }
    }
}

/// Keeps the front page's views at the top of the View menu, the current one checked.
@MainActor
final class PageViewsMenu: NSObject, NSMenuDelegate {
    static let shared = PageViewsMenu()

    private static let prefix = "view."

    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items where item.identifier?.rawValue.hasPrefix(Self.prefix) == true {
            menu.removeItem(item)
        }
        guard let page = Self.page, !page.views.isEmpty else { return }
        for (index, view) in page.views.enumerated() {
            let item = NSMenuItem(
                title: view.title, action: #selector(choose), keyEquivalent: "")
            item.identifier = NSUserInterfaceItemIdentifier(Self.prefix + view.id)
            item.representedObject = view.id
            item.target = self
            item.state = view.id == page.currentView ? .on : .off
            menu.insertItem(item, at: index)
        }
        let line = NSMenuItem.separator()
        line.identifier = NSUserInterfaceItemIdentifier(Self.prefix)
        menu.insertItem(line, at: page.views.count)
    }

    @objc private func choose(_ item: NSMenuItem) {
        guard let controller = Self.controller, let id = item.representedObject as? String
        else { return }
        controller.showView(id)
    }

    private static var controller: MainWindowController? {
        NSApp?.mainWindow?.windowController as? MainWindowController
    }

    private static var page: (any Page)? { controller?.page }
}

extension NSMenuItem {
    fileprivate func take(_ shortcut: Shortcut?) {
        guard let shortcut else { return }
        keyEquivalent = shortcut.key
        keyEquivalentModifierMask = shortcut.modifiers
    }
}

extension NSMenu {
    func descendant(titled title: String) -> NSMenu? {
        for item in items {
            guard let submenu = item.submenu else { continue }
            if item.title == title { return submenu }
            if let found = submenu.descendant(titled: title) { return found }
        }
        return nil
    }
}
