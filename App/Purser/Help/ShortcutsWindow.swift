import AppKit
import Observation
import SwiftUI

@MainActor @Observable
final class ShortcutSearch {
    var text = ""
}

/// Help › Keyboard Shortcuts.
struct ShortcutsView: View {
    let search: ShortcutSearch

    static let title = "Keyboard Shortcuts"

    var body: some View {
        let sections = ShortcutList.sections(matching: search.text)
        Form {
            ForEach(sections) { section in
                Section(section.menu) {
                    ForEach(section.rows) { row in
                        LabeledContent(row.title) {
                            Text(row.keys).foregroundStyle(.primary)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(row.title), \(row.spoken)")
                        .accessibilityAddTraits(.isStaticText)
                        .accessibilityIdentifier("shortcut")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .overlay {
            if sections.isEmpty { ContentUnavailableView.search(text: search.text) }
        }
        // Narrower, and the toolbar has no room for the title and the field.
        .frame(minWidth: 480, minHeight: 280)
    }
}

/// The window's toolbar holds the search field, and Find… (⌘F) goes to it.
@MainActor
final class ShortcutsWindow: NSObject, NSToolbarDelegate, NSSearchFieldDelegate {
    private static let shared = ShortcutsWindow()
    private static let search = NSToolbarItem.Identifier("search")

    private let model = ShortcutSearch()
    private let item = NSSearchToolbarItem(itemIdentifier: search)

    static func show() { shared.makeWindow().present() }

    private var window: SmallWindow?

    func makeWindow() -> SmallWindow {
        if let window { return window }
        let new = FindingWindow(
            "shortcuts", title: ShortcutsView.title, size: NSSize(width: 480, height: 600),
            content: ShortcutsView(search: model))
        new.find = { [item] in item.beginSearchInteraction() }
        // Else the field takes the title's room.
        item.searchField.widthAnchor.constraint(lessThanOrEqualToConstant: 200).isActive = true
        item.searchField.delegate = self
        item.searchField.setAccessibilityLabel("Search shortcuts")
        let toolbar = NSToolbar(identifier: "shortcuts")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        new.window?.toolbar = toolbar
        new.window?.toolbarStyle = .unified
        window = new
        return new
    }

    func controlTextDidChange(_ notification: Notification) {
        model.text = item.searchField.stringValue
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.search]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? { identifier == Self.search ? item : nil }
}

private final class FindingWindow: SmallWindow, CommandHandling {
    var find: () -> Void = {}

    func canPerform(_ command: CommandID) -> Bool { command == .find }
    func perform(_ command: CommandID) { if command == .find { find() } }
}
