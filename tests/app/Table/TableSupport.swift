import AppKit
import Foundation
import PurserKit

/// A made-up row, with the shapes a page's rows have.
struct Entry: Identifiable, Sendable, Equatable {
    var id: String
    var payee: String
    var amount = "-1.00"
    var day = "2026-12-01"
    var lines: [Entry]?
    var heads = false

    static func many(_ range: Range<Int>) -> [Entry] {
        range.map { Entry(id: "t\($0)", payee: "Payee \($0)", amount: "-\($0).50") }
    }
}

/// A table in a window that is never put on screen, so that it has a size, rows and a keyboard.
@MainActor
final class Bench {
    let table: TableController<Entry>
    let window: NSWindow
    let defaults: UserDefaults

    init(
        name: String = "test", outline: Bool = false, defaults: UserDefaults = MemoryDefaults(),
        glow: Duration = .seconds(4), reduced: Bool = false, extra: [TableColumn<Entry>] = [],
        set: (TableController<Entry>) -> Void = { _ in }
    ) {
        self.defaults = defaults
        table = TableController(
            name: name, columns: Self.columns + extra, children: outline ? { $0.lines } : nil,
            defaults: defaults, glowTime: glow, reducesMotion: { reduced })
        set(table)
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 424), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = table
        window.setContentSize(NSSize(width: 640, height: 424))
        window.layoutIfNeeded()
        window.makeFirstResponder(table.table)
    }

    static let columns: [TableColumn<Entry>] = [
        TableColumn("date", "Date", kind: .date, sortable: true) { CellContent($0.day) },
        TableColumn("payee", "Payee", sortable: true) { CellContent($0.payee) },
        TableColumn("amount", "Amount", kind: .amount, sortable: true) { CellContent($0.amount) },
        TableColumn("note", "Note", hidden: true) { CellContent("note \($0.id)") },
    ]

    var view: any NSTableView & TableHosting { table.table }
    var selected: [String] { table.selection.map(\.id) }

    func settle() {
        window.layoutIfNeeded()
        view.layoutSubtreeIfNeeded()
    }

    func press(_ characters: String, code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        window.firstResponder?.keyDown(with: event)
    }

    func pressReturn() { press("\r", code: 36) }
    func pressEscape() { press("\u{1B}", code: 53) }
    func pressTab() { press("\t", code: 48) }

    /// The words of a cell on screen.
    func text(_ row: Int, _ column: String) -> String? {
        let cell =
            view.view(
                atColumn: view.column(withIdentifier: .init(column)), row: row,
                makeIfNecessary: true) as? TableCellView
        return cell?.text
    }

    func cell(_ row: Int, _ column: String) -> TableCellView? {
        view.view(
            atColumn: view.column(withIdentifier: .init(column)), row: row, makeIfNecessary: true)
            as? TableCellView
    }

    func rightClick(_ row: Int) -> NSMenu? {
        let rect = view.rect(ofRow: row)
        let point = view.convert(NSPoint(x: rect.minX + 20, y: rect.midY), to: nil)
        return view.menu(
            for: NSEvent.mouseEvent(
                with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1)!)
    }

    /// The top edge of the rows on screen.
    var top: CGFloat {
        get { table.scrollView.contentView.bounds.minY }
        set { table.scroll(toY: newValue) }
    }
}

/// Chance that comes out the same in every run.
struct Chance: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}
