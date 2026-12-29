import AppKit

/// The commands every table answers when it, or something in it, has the keyboard. The menu bar
/// sends them to the first responder; they are dimmed where no table answers.
@MainActor
@objc protocol TableCommands {
    func toggleTableColumn(_ item: NSMenuItem)
    func sortTableByColumn(_ item: NSMenuItem)
}

/// Fills a Columns or a Sort By menu each time it opens: View › Columns and View › Sort By from
/// the table that has the keyboard, a header's menu from its own table.
@MainActor
final class TableMenu: NSObject, NSMenuDelegate {
    enum Kind { case columns, sortBy }

    /// View › Columns and View › Sort By.
    static let columns = TableMenu(.columns)
    static let sortBy = TableMenu(.sortBy)

    let menu: NSMenu
    private let kind: Kind
    private weak var table: (any TableHosting)?
    private let isFixed: Bool

    init(_ kind: Kind, of table: (any TableHosting)? = nil) {
        self.kind = kind
        self.table = table
        isFixed = table != nil
        menu = NSMenu(title: kind == .columns ? "Columns" : "Sort By")
        super.init()
        menu.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let choices = target?.choices.map { kind == .columns ? $0.columnChoices : $0.sortChoices }
        guard let choices, !choices.isEmpty else {
            let none = menu.addItem(withTitle: "No Table", action: nil, keyEquivalent: "")
            none.isEnabled = false
            return
        }
        if kind == .columns, let sets = target?.choices?.setItems, !sets.isEmpty {
            for item in sets { menu.addItem(item) }
            menu.addItem(.separator())
        }
        for choice in choices {
            let action: Selector =
                kind == .columns
                ? #selector(TableCommands.toggleTableColumn)
                : #selector(TableCommands.sortTableByColumn)
            let item = menu.addItem(withTitle: choice.title, action: action, keyEquivalent: "")
            item.representedObject = choice.id
            item.target = isFixed ? table : nil
        }
    }

    private var target: (any TableHosting)? {
        if isFixed { return table }
        return NSApp.target(forAction: #selector(TableCommands.toggleTableColumn))
            as? any TableHosting
    }
}

/// The views a table can be.
@MainActor
protocol TableHosting: NSTableView, TableCommands {
    var choices: (any TableChoices)? { get }
    /// Makes Tab go round the fields of the row that is edited, if one is.
    func orderFields()
}

extension TableHosting {
    /// Most tables edit nothing in place.
    func orderFields() {}

    /// A field that is always in its row, such as those of an import. The table keeps the first click
    /// on it to itself unless it is told not to, and what is typed next goes nowhere.
    func isField(_ responder: NSResponder) -> Bool {
        guard let field = responder as? NSTextField else { return false }
        return field.isEditable && field.isEnabled
    }

    /// Whether the menus have something of it to offer: columns under headings, or, in a list
    /// without either, an order.
    var hasMenus: Bool {
        guard let choices else { return false }
        return headerView != nil || (choices.columnChoices.isEmpty && !choices.sortChoices.isEmpty)
    }

    /// Sets the item's check mark; nil for an item that is not the table's.
    func validate(_ item: any NSValidatedUserInterfaceItem) -> Bool? {
        guard let choices else { return nil }
        let menuItem = item as? NSMenuItem
        let isSort = item.action == #selector(TableCommands.sortTableByColumn)
        let choice = (isSort ? choices.sortChoices : choices.columnChoices)
            .first { $0.id == menuItem?.representedObject as? String }
        switch item.action {
        case #selector(TableCommands.toggleTableColumn):
            menuItem?.state = choice?.isShown == true ? .on : .off
            return choice?.canHide ?? false
        case #selector(TableCommands.sortTableByColumn):
            menuItem?.state = choices.sort?.column == choice?.id ? .on : .off
            return choice?.sortable ?? false
        case #selector(NSText.copy(_:)):
            return choices.canCopy
        default:
            return nil
        }
    }
}
