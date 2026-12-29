import AppKit

/// Every shortcut of the app by its menu, read from the command table, so that it cannot say
/// anything else than the menu bar does.
enum ShortcutList {
    struct Row: Identifiable, Hashable {
        let id: String
        /// As the menu says it, with its submenu before it: "Schedule › Skip…".
        let title: String
        let keys: String
        /// The keys as they are read out: "Shift-Command-N".
        let spoken: String
    }

    struct Section: Identifiable {
        var id: String { menu }
        let menu: String
        let rows: [Row]
    }

    static func sections(of menus: [CommandTable.Menu] = CommandTable.menus) -> [Section] {
        menus.map { Section(menu: $0.title, rows: rows($0.entries, in: [$0.title])) }
            .filter { !$0.rows.isEmpty }
    }

    /// Those with every word of `text` in their menu, their title or their keys, written either way.
    static func sections(matching text: String) -> [Section] {
        let words = text.split(whereSeparator: \.isWhitespace)
        return sections().compactMap { section in
            let rows = section.rows.filter { row in
                let line = [section.menu, row.title, row.keys, row.spoken].joined(separator: " ")
                return words.allSatisfy { line.localizedStandardContains($0) }
            }
            return rows.isEmpty ? nil : Section(menu: section.menu, rows: rows)
        }
    }

    private static func rows(_ entries: [MenuEntry], in path: [String]) -> [Row] {
        func row(_ title: String, _ shortcut: Shortcut?) -> [Row] {
            guard let shortcut else { return [] }
            return [
                Row(
                    id: (path + [title]).joined(separator: "/"),
                    title: (path.dropFirst() + [title]).joined(separator: " › "),
                    keys: shortcut.description, spoken: spoken(shortcut))
            ]
        }
        return entries.flatMap { entry -> [Row] in
            switch entry {
            case .command(let command): row(title(of: command), command.shortcut)
            case .system(let title, _, let shortcut, _): row(title, shortcut)
            case .submenu(_, let title, let entries): rows(entries, in: path + [title])
            case .separator, .pageViews, .services: []
            }
        }
    }

    /// The menu says Show or Hide, whichever comes next. The list is about both.
    static func title(of command: Command) -> String {
        guard command.id.rawValue.hasPrefix("toggle") else { return command.title }
        for word in ["Show ", "Hide "] where command.title.hasPrefix(word) {
            return "Show or Hide " + command.title.dropFirst(word.count)
        }
        return command.title
    }

    private static let names: [Character: String] = [
        "⌃": "Control", "⌥": "Option", "⇧": "Shift", "⌘": "Command", "↑": "Up Arrow",
        "↓": "Down Arrow", "←": "Left Arrow", "→": "Right Arrow", "↩": "Return", "⌫": "Delete",
        "[": "Left Bracket", "]": "Right Bracket", ",": "Comma",
    ]

    static func spoken(_ shortcut: Shortcut) -> String {
        shortcut.description.map { names[$0] ?? String($0) }.joined(separator: "-")
    }
}
