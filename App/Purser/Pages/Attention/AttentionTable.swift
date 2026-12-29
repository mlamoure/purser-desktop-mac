import AppKit

/// The list's own system table: Return is the open item's, and the menus that a table answers.
///
/// The table kit's rows are all as tall as each other, and this list's open row is as tall as what
/// it shows.
final class AttentionTable: NSTableView, TableHosting {
    weak var sorting: (any TableChoices)?
    var choices: (any TableChoices)? { sorting }

    /// Return or Enter. False when there is nothing it could do.
    var onReturn: () -> Bool = { false }
    /// Up or down by one item.
    var onStep: (Int) -> Void = { _ in }
    var rowMenu: (Int) -> NSMenu? = { _ in nil }

    /// The list, or a control in its open row, has the keyboard.
    var hasKeyboard: Bool {
        guard let responder = window?.firstResponder else { return false }
        if responder === self { return true }
        // A field's editor is not in the field.
        let view = (responder as? NSText).flatMap { $0.delegate as? NSView } ?? responder as? NSView
        return view?.isDescendant(of: self) == true
    }

    private static func isReturn(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        return modifiers.isEmpty
            && (event.specialKey == .carriageReturn || event.specialKey == .enter)
    }

    /// The menu's Edit has Return too, and menus are asked before the key reaches the list. Here
    /// Return is the default button's: one in the row, which a price has once it is typed, or else
    /// the open item's. A field passes its Return on when its editing has ended.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard event.type == .keyDown, Self.isReturn(event), hasKeyboard,
            !(window?.firstResponder is NSText)
        else { return false }
        if !onReturn() { NSSound.beep() }
        return true
    }

    /// Tab goes from the last control in the rows to what follows the list.
    func leadOutOfRows() {
        func controls(in view: NSView) -> [NSView] {
            view.subviews.flatMap { ($0.canBecomeKeyView ? [$0] : []) + controls(in: $0) }
        }
        let last = controls(in: self).max {
            let (one, other) = (convert($0.bounds, from: $0), convert($1.bounds, from: $1))
            return (one.minY, one.minX) < (other.minY, other.minX)
        }
        last?.nextKeyView = nextKeyView
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch event.specialKey {
        case .carriageReturn?, .enter?:
            if !Self.isReturn(event) || !onReturn() { NSSound.beep() }
        case .upArrow? where modifiers.isEmpty: onStep(-1)
        case .downArrow? where modifiers.isEmpty: onStep(1)
        default: super.keyDown(with: event)
        }
    }

    /// Escape in a field of the open row goes back to the list.
    override func cancelOperation(_ sender: Any?) {
        if window?.firstResponder !== self, hasKeyboard {
            window?.makeFirstResponder(self)
        } else {
            nextResponder?.tryToPerform(#selector(cancelOperation), with: sender)
        }
    }

    override func validateProposedFirstResponder(
        _ responder: NSResponder, for event: NSEvent?
    ) -> Bool { true }

    override func menu(for event: NSEvent) -> NSMenu? {
        rowMenu(row(at: convert(event.locationInWindow, from: nil)))
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        validate(item) ?? super.validateUserInterfaceItem(item)
    }

    func toggleTableColumn(_ item: NSMenuItem) {}

    func sortTableByColumn(_ item: NSMenuItem) {
        (item.representedObject as? String).map { choices?.sort(by: $0) }
    }

    /// Puts the keyboard in the open row's first field or choice. False when it has none.
    func focusControl(inRow row: Int) -> Bool {
        guard row >= 0, let cell = view(atColumn: 0, row: row, makeIfNecessary: true),
            let control = Self.control(in: cell)
        else { return false }
        return window?.makeFirstResponder(control) == true
    }

    static func control(in view: NSView) -> NSView? {
        if view.isHidden { return nil }
        if let field = view as? NSTextField, field.isEditable, field.isEnabled { return field }
        if let choice = view as? RadioChoice, choice.isEnabled { return choice }
        for part in view.subviews {
            if let found = control(in: part) { return found }
        }
        return nil
    }
}

/// The open item is grey, whoever has the keyboard: it holds text and buttons that would not read
/// on the accent colour.
final class AttentionRowView: NSTableRowView {
    override var isEmphasized: Bool {
        get { false }
        set {}
    }
}
