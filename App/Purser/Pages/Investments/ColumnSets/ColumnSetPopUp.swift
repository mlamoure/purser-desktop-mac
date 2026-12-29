import AppKit
import Observation
import PurserKit
import SwiftUI

/// The columns of the holdings as they stand, in their order, for the header and the menus.
@MainActor @Observable final class ShownColumns {
    var ordered: [HoldingColumn] = []
}

/// What a column set can be: one of Purser's, or one the person made.
enum ColumnSetChoice: Hashable {
    case builtIn(HoldingColumnSet)
    case saved(SavedColumnSet)

    var title: String {
        switch self {
        case .builtIn(let set): set.title
        case .saved(let set): set.name
        }
    }

    /// The set that is shown. The person's own comes first: Purser's are the same in any order.
    @MainActor static func shown(
        _ columns: [HoldingColumn], among sets: SavedColumnSets
    ) -> ColumnSetChoice? {
        sets.shown(columns).map(Self.saved)
            ?? HoldingColumnSet.of(Set(columns)).map(Self.builtIn)
    }

    @MainActor static func all(_ sets: SavedColumnSets) -> [ColumnSetChoice] {
        HoldingColumnSet.allCases.map(Self.builtIn) + sets.all.map(Self.saved)
    }
}

struct ColumnSetActions {
    let choose: (ColumnSetChoice) -> Void
    let new: () -> Void
    /// Changes the set that is shown, when it is the person's own.
    let edit: () -> Void
}

/// The menu of the sets: Purser's, the person's, and the two commands on them. The header's pop-up
/// button, View › Columns and the menu of the table's headings all have it.
@MainActor enum ColumnSetMenu {
    static func items(
        shown: ColumnSetChoice?, sets: SavedColumnSets, actions: ColumnSetActions
    ) -> [NSMenuItem] {
        func item(_ choice: ColumnSetChoice) -> NSMenuItem {
            let item = ActionItem(choice.title) { actions.choose(choice) }
            item.state = choice == shown ? .on : .off
            return item
        }
        let own = sets.all.map { item(.saved($0)) }
        let edit = ActionItem("Edit Column Set…", run: actions.edit)
        // Without an action a menu that validates its own items dims it too.
        if case .saved = shown {
        } else {
            edit.action = nil
            edit.isEnabled = false
        }
        return HoldingColumnSet.allCases.map { item(.builtIn($0)) }
            + (own.isEmpty ? [] : [.separator()] + own)
            + [.separator(), ActionItem("New Column Set…", run: actions.new), edit]
    }
}

/// The set that is shown, with the others in its menu.
struct ColumnSetPopUp: NSViewRepresentable {
    let columns: [HoldingColumn]
    let sets: SavedColumnSets
    let actions: ColumnSetActions

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.controlSize = .small
        button.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        button.setAccessibilityLabel("Columns")
        button.setAccessibilityIdentifier("holdings.columns")
        button.menu?.autoenablesItems = false
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        let shown = ColumnSetChoice.shown(columns, among: sets)
        // The button shows what the table does, whatever was chosen in its menu.
        let actions = ColumnSetActions(
            choose: { [actions] in actions.choose($0) },
            new: { [actions, weak button] in
                Self.select(shown, in: button)
                actions.new()
            },
            edit: { [actions, weak button] in
                Self.select(shown, in: button)
                actions.edit()
            })
        button.menu?.items = ColumnSetMenu.items(shown: shown, sets: sets, actions: actions)
        if shown == nil {
            // The person's own choice of columns is none of the sets.
            let custom = NSMenuItem(title: "Custom", action: nil, keyEquivalent: "")
            button.menu?.insertItem(custom, at: 0)
            button.menu?.insertItem(.separator(), at: 1)
        }
        Self.select(shown, in: button)
        button.invalidateIntrinsicContentSize()
    }

    private static func select(_ shown: ColumnSetChoice?, in button: NSPopUpButton?) {
        guard let button else { return }
        let index = button.itemArray.firstIndex { $0.state == .on && $0.title == shown?.title }
        button.selectItem(at: index ?? 0)
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context
    ) -> CGSize? {
        // A long name is cut, and does not push the other choices away.
        CGSize(
            width: min(nsView.intrinsicContentSize.width, 180),
            height: nsView.intrinsicContentSize.height)
    }
}
