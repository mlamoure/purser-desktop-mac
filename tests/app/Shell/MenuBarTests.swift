import AppKit
import Testing

/// The menu bar against the table in menus.txt, beside this file.
@MainActor @Suite struct MenuBarTests {
    private struct Entry: Hashable, CustomStringConvertible {
        let title: String
        var keys: String?
        var description: String { [title, keys].compactMap(\.self).joined(separator: " ") }
    }

    /// Items the system's own menus have, which the table leaves out or names without their keys.
    private let system: Set<Entry> = [
        Entry(title: "Hide Others", keys: "⌥⌘H"), Entry(title: "Show All"),
        Entry(title: "Services"),
    ]
    private let systemKeys = [
        "Cut": "⌘X", "Copy": "⌘C", "Paste": "⌘V", "Enter Full Screen": "⌃⌘F",
    ]

    private static func table() throws -> [(menu: String, entries: [Entry])] {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "menus.txt")
        return try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
            .filter { $0.hasPrefix("| ") && !$0.hasPrefix("| Menu ") }
            .map { line in
                let cells = line.split(separator: "|").map {
                    $0.trimmingCharacters(in: .whitespaces)
                }
                return (cells[0], cells[1].components(separatedBy: " · ").flatMap(entries))
            }
    }

    private static func entries(_ text: String) -> [Entry] {
        if text == "Cut, Copy, Paste" { return ["Cut", "Copy", "Paste"].map { Entry(title: $0) } }
        // Filled by the page in front, and the system's own search field.
        if text.hasPrefix("the page's views") || text == "Search" { return [] }
        var title = text.replacingOccurrences(of: " ▸", with: "")
        var keys: String?
        if let last = title.split(separator: " ").last,
            last.contains(where: { "⌘⌥⇧⌃↩".contains($0) })
        {
            keys = String(last)
            title = String(title.dropLast(last.count + 1))
        }
        return [Entry(title: title, keys: keys)]
    }

    private static func keys(_ item: NSMenuItem) -> String? {
        guard !item.keyEquivalent.isEmpty else { return nil }
        let flags = item.keyEquivalentModifierMask
        let symbols: [(NSEvent.ModifierFlags, String)] = [
            (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘"),
        ]
        let special = [
            NSUpArrowFunctionKey: "↑", NSDownArrowFunctionKey: "↓", NSLeftArrowFunctionKey: "←",
            NSRightArrowFunctionKey: "→", NSCarriageReturnCharacter: "↩",
            NSBackspaceCharacter: "⌫",
        ]
        let key = item.keyEquivalent.unicodeScalars.first.map { Int($0.value) }
        return symbols.filter { flags.contains($0.0) }.map(\.1).joined()
            + (key.flatMap { special[$0] } ?? item.keyEquivalent.uppercased())
    }

    private static func all(_ menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { [$0] + ($0.submenu.map(all) ?? []) }
    }

    @Test func everyCommandOfTheTableIsThereInItsOrder() throws {
        let table = try Self.table()
        let bar = MainMenu.make()
        #expect(bar.items.map(\.title) == table.map(\.menu))
        #expect(table.count == 10)
        for (menu, wanted) in table {
            let items = try #require(bar.descendant(titled: menu)).items
                .filter { !$0.isSeparatorItem }
                .map { Entry(title: $0.title, keys: Self.keys($0)) }
                .filter { menu != "Purser" || !system.contains($0) || $0.title == "Services" }
            let expected = wanted.map { entry in
                var entry = entry
                entry.keys = entry.keys ?? systemKeys[entry.title]
                if menu == "Purser", ["Hide", "Quit"].contains(entry.title) {
                    entry = Entry(title: entry.title + " Purser", keys: entry.keys)
                }
                // Its title follows what is shown.
                for word in ["Hide ", "Show "] where entry.title.hasPrefix("Show or Hide ") {
                    let said = Entry(
                        title: word + entry.title.dropFirst("Show or Hide ".count),
                        keys: entry.keys)
                    if items.contains(said) { return said }
                }
                return entry
            }
            #expect(items == expected, "\(menu)")
        }
    }

    @Test func noShortcutIsUsedTwiceAndNoneIsABareLetter() {
        var owners: [String: String] = [:]
        for item in Self.all(MainMenu.make()) {
            guard let keys = Self.keys(item) else { continue }
            if let owner = owners[keys] {
                // The agent's pane is in two menus, as one command.
                #expect(owner == item.title, "\(keys)")
            }
            owners[keys] = item.title
            let isBare = item.keyEquivalentModifierMask.isDisjoint(with: [.command, .control])
            #expect(!isBare || keys == "↩", "\(item.title) \(keys)")
        }
        #expect(owners.count > 50)
    }

    @Test func everyCommandHasOnePlace() {
        #expect(CommandTable.commands.count == CommandID.allCases.count)
        let ids = Self.all(MainMenu.make()).compactMap(\.identifier?.rawValue)
        for id in CommandID.allCases { #expect(ids.contains(id.rawValue), "\(id)") }
        for id in SubmenuID.allCases { #expect(ids.contains(id.rawValue), "\(id)") }
    }

    /// The system has symbols for its own commands, and hides them.
    @Test func aCommandHasNoIcon() {
        for item in Self.all(MainMenu.make())
        where item.identifier.flatMap({ CommandID(rawValue: $0.rawValue) }) != nil {
            #expect(item.image == nil)
        }
    }

    @Test func theSystemsCommandsExist() {
        for item in Self.all(MainMenu.make()) where item.target == nil && item.submenu == nil {
            guard let action = item.action else { continue }
            let known: [NSObject.Type] = [
                NSApplication.self, NSWindow.self, NSTextView.self, NSDocument.self,
                NSPrintInfo.self,
            ]
            let isUndo = ["undo:", "redo:"].contains(NSStringFromSelector(action))
            #expect(
                isUndo || known.contains { $0.instancesRespond(to: action) }, "\(item.title)")
        }
    }

    @Test func theTablesMenusAreInTheViewMenu() throws {
        // They are shared, so a second menu bar takes them over from the first.
        let first = MainMenu.make()
        let view = try #require(MainMenu.make().descendant(titled: "View"))
        for (title, table) in [("Columns", TableMenu.columns), ("Sort By", .sortBy)] {
            let item = try #require(view.items.first { $0.title == title })
            #expect(item.submenu === table.menu && item.isEnabled, "\(title)")
            #expect(table.menu.delegate === table)
            #expect(first.descendant(titled: title) == nil)
        }
    }

    @Test func aSubmenuWithNothingInItIsDimmed() throws {
        let menu = try #require(MainMenu.make().descendant(titled: "Account"))
        let empty = try #require(menu.items.first { $0.title == "Loan" })
        #expect(empty.isEnabled)
        empty.submenu?.removeAllItems()
        #expect(!empty.isEnabled)
        empty.submenu?.addItem(withTitle: "A Command…", action: nil, keyEquivalent: "")
        #expect(empty.isEnabled)
    }
}
