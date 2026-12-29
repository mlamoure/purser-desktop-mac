import AppKit
import PurserKit

/// A main window's toolbar. Every window has the same items, so an arrangement the person makes
/// holds in all of them; what a page brings (its views, its commands) goes into two of the items.
@MainActor
final class MainToolbar: NSObject {
    private enum ID {
        static let toolbar = NSToolbar.Identifier("main")
        static let history = NSToolbarItem.Identifier("history")
        static let views = NSToolbarItem.Identifier("views")
        static let commands = NSToolbarItem.Identifier("commands")
        static let options = NSToolbarItem.Identifier("options")
        static let filter = NSToolbarItem.Identifier("filter")
        static let search = NSToolbarItem.Identifier("search")
        static let ask = NSToolbarItem.Identifier("ask")
        static let agent = NSToolbarItem.Identifier("agent")
        /// Not there until the person puts it there.
        static let share = NSToolbarItem.Identifier("share")

        static let all: [NSToolbarItem.Identifier] = [
            .toggleSidebar, .sidebarTrackingSeparator, history, .flexibleSpace, views, commands,
            filter, options, search, ask, agent,
        ]
    }

    private weak var window: MainWindowController?
    private let views = NSSegmentedControl()
    private let commands = NSSegmentedControl()
    /// Holds the page's own button.
    private let filter = NSStackView()
    private let searchItem = NSSearchToolbarItem(itemIdentifier: ID.search)
    private var items: [NSToolbarItem.Identifier: NSToolbarItem] = [:]
    /// Where a question about the page is asked.
    var askItem: NSToolbarItem? { items[ID.ask] }
    private var shownViews: [PageView] = []
    private var shownCommands: [CommandID] = []
    /// Nil until the item has a form of ours: the system gives it one that does nothing.
    private var filterIsMenu: Bool?

    func make(for window: MainWindowController) -> NSToolbar {
        self.window = window
        items = [
            ID.history: historyItem(), ID.views: viewsItem(), ID.commands: commandsItem(),
            ID.filter: filterItem(), ID.options: optionsItem(), ID.search: search(),
            ID.ask: button(ID.ask, .askAboutSelection, "Ask", symbol: "text.bubble"),
            ID.agent: button(ID.agent, .toggleAgent, "Agent", symbol: "sidebar.trailing"),
            ID.share: button(ID.share, .share, "Share", symbol: "square.and.arrow.up"),
        ]
        let toolbar = NSToolbar(identifier: ID.toolbar)
        toolbar.delegate = self
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        toolbar.displayMode = .iconOnly
        refresh(nil)
        return toolbar
    }

    /// Shows what the page brings. Without views or commands of its own its item is not there.
    ///
    /// At once: where the search field has to become a button for it, macOS 26 fades from one to the
    /// other, and in a window that is only just opening the button often stays empty.
    func refresh(_ page: (any Page)?) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            fill(for: page)
            window?.window?.layoutIfNeeded()
        }
    }

    private func fill(for page: (any Page)?) {
        let new = page?.views ?? []
        if new != shownViews {
            shownViews = new
            views.segmentCount = new.count
            for (index, view) in new.enumerated() {
                views.setLabel(view.title, forSegment: index)
                views.setWidth(0, forSegment: index)
            }
        }
        views.selectedSegment = new.firstIndex { $0.id == page?.currentView } ?? -1
        items[ID.views]?.isHidden = new.isEmpty
        let own = page?.toolbarCommands ?? []
        if own != shownCommands {
            shownCommands = own
            commands.segmentCount = own.count
            for (index, id) in own.enumerated() {
                commands.setImage(id.image, forSegment: index)
                commands.setWidth(0, forSegment: index)
            }
        }
        items[ID.commands]?.isHidden = own.isEmpty
        let button = page?.toolbarFilter
        if button !== filter.arrangedSubviews.first {
            for old in filter.arrangedSubviews { old.removeFromSuperview() }
            if let button { filter.addArrangedSubview(button) }
        }
        items[ID.filter]?.isHidden = button == nil
        showFilterForm(isMenu: page?.filterMenu.isEmpty == false)
        items[ID.options]?.isHidden = window?.route.account == nil
        // The menu under the field's magnifying glass.
        searchItem.searchField.searchMenuTemplate = page?.searchMenu
        for item in items.values { item.validate() }
    }

    /// How many answers of the agent nobody has seen.
    func showUnseen(_ count: Int) {
        askItem?.badge = count > 0 ? .count(count) : nil
    }

    // MARK: Filter

    /// A submenu of the page's choices, or the command that opens its panel.
    private func showFilterForm(isMenu: Bool) {
        guard isMenu != filterIsMenu else { return }
        filterIsMenu = isMenu
        items[ID.filter]?.menuFormRepresentation =
            isMenu ? submenu("Filter") : CommandCenter.menuItem(.showFilter)
    }

    /// In a popover at its item, or under the title where the person took that out of the toolbar.
    func showFilter() {
        guard let panel = window?.page?.filterPanel, let frame = window?.window else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = panel
        if let item = items[ID.filter], frame.toolbar?.items.contains(item) == true {
            popover.show(relativeTo: item)
        } else if let content = frame.contentView {
            let top = NSRect(
                x: content.bounds.midX, y: frame.contentLayoutRect.maxY - 1, width: 1, height: 1)
            popover.show(relativeTo: top, of: content, preferredEdge: .minY)
        }
    }

    // MARK: Search

    var searchText: String {
        get { searchItem.searchField.stringValue }
        set {
            if searchItem.searchField.stringValue != newValue {
                searchItem.searchField.stringValue = newValue
            }
        }
    }

    /// The toolbar opens the field first and gives it the keyboard after that.
    func beginSearch() {
        if searchItem.isVisible {
            (window?.window as? MainWindow)?.holdKeys(for: searchItem.searchField)
        }
        searchItem.beginSearchInteraction()
    }

    @objc private func searched(_ field: NSSearchField) { window?.searched(field.stringValue) }

    // MARK: Items

    /// What an item is in the overflow menu, and in a toolbar that shows text only, where it is a
    /// choice or several commands. It is filled when it is opened.
    private func submenu(_ title: String) -> NSMenuItem {
        let form = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        form.submenu = NSMenu(title: title)
        form.submenu?.delegate = self
        return form
    }

    private func search() -> NSToolbarItem {
        searchItem.label = "Search"
        searchItem.paletteLabel = "Search"
        searchItem.toolTip = "Search"
        searchItem.searchField.placeholderString = "Search"
        searchItem.searchField.setAccessibilityLabel("Search")
        searchItem.searchField.target = self
        searchItem.searchField.action = #selector(searched)
        searchItem.menuFormRepresentation = CommandCenter.menuItem(.find)
        return searchItem
    }

    private func button(
        _ id: NSToolbarItem.Identifier, _ command: CommandID, _ label: String, symbol: String
    ) -> NSToolbarItem {
        let item = CommandToolbarItem(itemIdentifier: id)
        item.command = command
        item.window = window
        item.label = label
        item.paletteLabel = label
        item.toolTip = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.isBordered = true
        item.target = item
        item.action = #selector(CommandToolbarItem.press)
        item.menuFormRepresentation = CommandCenter.menuItem(command)
        return item
    }

    private func historyItem() -> NSToolbarItem {
        let group = NSToolbarItemGroup(itemIdentifier: ID.history)
        group.subitems = [
            button(.init("back"), .goBack, "Back", symbol: "chevron.backward"),
            button(.init("forward"), .goForward, "Forward", symbol: "chevron.forward"),
        ]
        group.label = "Back/Forward"
        group.paletteLabel = "Back/Forward"
        group.toolTip = "Back/Forward"
        group.isNavigational = true
        // Its two buttons have the forms. With one of its own the toolbar shows one word for both,
        // and macOS 26 then looks for the second and stops the app.
        return group
    }

    private func viewsItem() -> NSToolbarItem {
        views.trackingMode = .selectOne
        views.segmentStyle = .automatic
        views.target = self
        views.action = #selector(chooseView)
        views.setAccessibilityLabel("View")
        views.setAccessibilityIdentifier("toolbar.views")
        let item = NSToolbarItem(itemIdentifier: ID.views)
        item.label = "View"
        item.paletteLabel = "View"
        item.toolTip = "View"
        item.view = views
        item.menuFormRepresentation = submenu("View")
        return item
    }

    @objc private func chooseView() {
        guard shownViews.indices.contains(views.selectedSegment) else { return }
        window?.showView(shownViews[views.selectedSegment].id)
    }

    private func filterItem() -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: ID.filter)
        item.label = "Filter"
        item.paletteLabel = "Filter"
        item.toolTip = "Filter"
        item.view = filter
        return item
    }

    /// The Account menu's options on the account that the window shows.
    private func optionsItem() -> NSToolbarItem {
        let item = AccountOptionsItem(itemIdentifier: ID.options)
        item.onValidate = { [weak self] in self?.window?.accountOptions.menuItems().isEmpty == false
        }
        item.label = "Account Options"
        item.paletteLabel = "Account Options"
        item.toolTip = "Account Options"
        item.image = NSImage(
            systemSymbolName: "ellipsis", accessibilityDescription: "Account Options")
        item.isBordered = true
        item.showsIndicator = false
        item.menu = NSMenu(title: "Account Options")
        item.menu.delegate = self
        item.menuFormRepresentation = submenu("Account Options")
        return item
    }

    private func commandsItem() -> NSToolbarItem {
        commands.trackingMode = .momentary
        commands.segmentStyle = .automatic
        commands.target = self
        commands.action = #selector(performPageCommand)
        commands.setAccessibilityLabel("Page Commands")
        commands.setAccessibilityIdentifier("toolbar.commands")
        let item = PageCommandsItem(itemIdentifier: ID.commands)
        item.label = "Page Commands"
        item.paletteLabel = "Page Commands"
        item.toolTip = "Page Commands"
        item.view = commands
        item.onValidate = { [weak self] in self?.validateCommands() }
        item.menuFormRepresentation = submenu("Page Commands")
        return item
    }

    @objc private func performPageCommand() {
        guard shownCommands.indices.contains(commands.selectedSegment) else { return }
        CommandCenter.shared.perform(shownCommands[commands.selectedSegment], from: window?.window)
    }

    private func validateCommands() {
        for (index, id) in shownCommands.enumerated() {
            let center = CommandCenter.shared
            let title = center.title(of: id, from: window?.window)
            let status = center.status(of: id, from: window?.window)
            commands.setEnabled(center.canPerform(id, from: window?.window), forSegment: index)
            commands.setToolTip(status.reason ?? title, forSegment: index)
            commands.setImage(status.isRunning ? Self.running(title) : id.image, forSegment: index)
        }
    }
}

extension MainToolbar {
    /// The symbol of any command that is on its way.
    private static func running(_ title: String) -> NSImage? {
        NSImage(systemSymbolName: "progress.indicator", accessibilityDescription: title)
    }
}

extension MainToolbar: NSToolbarDelegate {
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        ID.all
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        ID.all + [ID.share, .space]
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar inserted: Bool
    ) -> NSToolbarItem? {
        items[id]
    }
}

extension MainToolbar: NSMenuDelegate {
    // The options of an account, and the submenus that items are in the overflow menu and in a
    // toolbar that shows text only.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.items =
            switch menu.title {
            case "Page Commands": shownCommands.map(CommandCenter.menuItem)
            case "Account Options": window?.accountOptions.menuItems() ?? []
            case "Filter": window?.page?.filterMenu ?? []
            default:
                shownViews.map { view in
                    ActionItem(view.title, isOn: window?.page?.currentView == view.id) {
                        [weak self] in self?.window?.showView(view.id)
                    }
                }
            }
    }
}

/// A button for a command. It asks its own window, which need not be the one with the keyboard.
private final class CommandToolbarItem: NSToolbarItem {
    var command: CommandID?
    weak var window: MainWindowController?

    override func validate() {
        guard let command else { return }
        let center = CommandCenter.shared
        isEnabled = center.canPerform(command, from: window?.window)
        toolTip = center.title(of: command, from: window?.window)
    }

    @objc func press() {
        if let command { CommandCenter.shared.perform(command, from: window?.window) }
    }
}

private final class PageCommandsItem: NSToolbarItem {
    var onValidate: () -> Void = {}
    override func validate() { onValidate() }
}

private final class AccountOptionsItem: NSMenuToolbarItem {
    var onValidate: () -> Bool = { false }
    override func validate() { isEnabled = onValidate() }
}

extension CommandID {
    /// The symbol of a command that a page puts in the toolbar. One symbol has one meaning, so
    /// they are all here. Register a page's here.
    @MainActor fileprivate var image: NSImage? {
        let symbol =
            switch self {
            case .newTransaction: "plus"
            case .newSchedule: "calendar.badge.plus"
            case .detectSchedules: "sparkle.magnifyingglass"
            case .syncNow, .syncAllAccounts: "arrow.trianglehead.2.clockwise"
            case .newAccount: "plus.square"
            case .addPosition: "plus.circle"
            case .newBudgetLine: "text.badge.plus"
            case .reconcile: "checkmark.seal"
            case .previousPeriod: "chevron.left"
            case .nextPeriod: "chevron.right"
            case .printPage: "printer"
            case .exportFile: "arrow.up.document"
            default: "ellipsis"
            }
        return NSImage(
            systemSymbolName: symbol,
            accessibilityDescription: CommandTable.commands[self]?.title ?? rawValue)
    }
}
