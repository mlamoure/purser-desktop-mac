import AppKit
import PurserKit

// The column sets of the holdings: which columns stand in the table, and in what order.

extension HoldingsController {
    var columnSets: SavedColumnSets { .of(session.preferences) }

    var columnSetActions: ColumnSetActions {
        ColumnSetActions(
            choose: { [weak self] in self?.choose($0) },
            new: { [weak self] in self?.editColumnSet(nil) },
            edit: { [weak self] in
                guard let self, let set = columnSets.shown(shown.ordered) else { return }
                editColumnSet(set)
            })
    }

    /// Of View › Columns and of the menu of the table's headings.
    var columnSetItems: [NSMenuItem] {
        ColumnSetMenu.items(
            shown: ColumnSetChoice.shown(shown.ordered, among: columnSets), sets: columnSets,
            actions: columnSetActions)
    }

    func choose(_ choice: ColumnSetChoice) {
        switch choice {
        // Purser's sets have the usual order, whatever a set of the person's own left behind.
        case .builtIn(let set):
            show(HoldingsColumns.order.filter(set.columns.contains))
        case .saved(let set): show(set.columns)
        }
    }

    private func editColumnSet(_ set: SavedColumnSet?) {
        guard let window = view.window else { return }
        let editor = ColumnSetEditor(columnSets, editing: set, from: shown.ordered)
        ColumnSetSheet(editor: editor) { [weak self] in self?.choose(.saved($0)) }
            .present(in: window)
            .contentView?.setAccessibilityLabel(editor.title)
    }
}
