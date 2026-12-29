import AppKit
import Testing

/// Keyboard Shortcuts against the menu bar the app really has.
@MainActor @Suite struct ShortcutListTests {
    /// The menu bar's own items with keys, as "File/New Tab ⌘T".
    private static func inTheMenuBar() -> Set<String> {
        func walk(_ menu: NSMenu, _ path: [String]) -> [String] {
            menu.items.flatMap { item -> [String] in
                if let submenu = item.submenu { return walk(submenu, path + [item.title]) }
                guard !item.keyEquivalent.isEmpty else { return [] }
                let id = item.identifier.flatMap { CommandID(rawValue: $0.rawValue) }
                let title = id.flatMap { CommandTable.commands[$0] }.map(ShortcutList.title)
                let flags = item.keyEquivalentModifierMask.rawValue
                return [
                    (path + [title ?? item.title]).joined(separator: "/")
                        + " \(flags) \(item.keyEquivalent)"
                ]
            }
        }
        return Set(walk(MainMenu.make(), []))
    }

    private static func listed(_ sections: [ShortcutList.Section]) -> Set<String> {
        Set(
            sections.flatMap(\.rows).map { row in
                let shortcut = Shortcut(row.keys)
                return "\(row.id) \(shortcut.modifiers.rawValue) \(shortcut.key)"
            })
    }

    @Test func everyShortcutOfTheMenuBarIsListed() {
        let wanted = Self.inTheMenuBar()
        #expect(wanted.count > 50)
        #expect(Self.listed(ShortcutList.sections()) == wanted)
        let commands = CommandTable.commands.values.filter { $0.shortcut != nil }
        let titles = ShortcutList.sections().flatMap(\.rows).map(\.title)
        for command in commands {
            let title = ShortcutList.title(of: command)
            #expect(titles.contains { $0 == title || $0.hasSuffix(" › \(title)") }, "\(title)")
        }
    }

    @Test func theyAreByMenuInTheMenuBarsOrder() {
        let menus = ShortcutList.sections().map(\.menu)
        #expect(menus == CommandTable.menus.map(\.title).filter(menus.contains))
        #expect(menus.first == "Purser" && menus.contains("Agent"))
    }

    @Test func aSubmenusCommandNamesIt() {
        let menus: [CommandTable.Menu] = [
            (
                "Transaction",
                [
                    .submenu(.schedule, "Schedule", [.item(.skipOccurrence, "Skip…", "⌥⌘K")]),
                    .item(.toggleSidebar, "Hide Sidebar", "⌃⌘S"), .item(.voidTransaction, "Void…"),
                ]
            ), ("Empty", [.separator]),
        ]
        let sections = ShortcutList.sections(of: menus)
        #expect(sections.map(\.menu) == ["Transaction"])
        #expect(sections[0].rows.map(\.title) == ["Schedule › Skip…", "Show or Hide Sidebar"])
        #expect(sections[0].rows.map(\.spoken) == ["Option-Command-K", "Control-Command-S"])
    }

    @Test(arguments: [
        ("new tab", "New Tab"), ("⌘T", "New Tab"), ("command-t", "New Tab"),
        ("go budgets", "Budgets"), ("SIDEBAR", "Show or Hide Sidebar"),
        ("hide agent", "Show or Hide Agent"),
    ])
    func theSearchFindsIt(text: String, title: String) {
        let found = ShortcutList.sections(matching: text).flatMap(\.rows).map(\.title)
        #expect(found.contains(title))
        #expect(found.count < 12)
    }

    @Test func aSearchCanFindNothingAndAnEmptyOneFindsAll() {
        #expect(ShortcutList.sections(matching: "no such command").isEmpty)
        let all = ShortcutList.sections()
        #expect(ShortcutList.sections(matching: "  ").map(\.id) == all.map(\.id))
    }
}
