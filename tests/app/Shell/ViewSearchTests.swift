import AppKit
import PurserKit
import Testing

/// macOS asks for the page's table for items of a menu that opens. A search that looks twice at the
/// view it finds something in looks 4,096 times at what lies twelve levels deep (#152).
@MainActor @Suite struct ViewSearchTests {
    /// Every search here asks a view first whether it is hidden.
    private final class Level: NSView {
        static var asked = 0
        override var isHidden: Bool {
            get {
                Self.asked += 1
                return super.isHidden
            }
            set { super.isHidden = newValue }
        }
    }

    /// `view` inside twelve others, each with an empty one before it.
    private func twelveDeep(_ view: NSView) -> NSView {
        (0..<12).reduce(view) { inner, _ in
            let outer = Level()
            outer.addSubview(Level())
            outer.addSubview(inner)
            return outer
        }
    }

    /// How often `search` asked a view, once it has found `view`.
    private func asked(for view: NSView, _ search: (NSView) -> NSView?) -> Int {
        let page = twelveDeep(view)
        Level.asked = 0
        let found = search(page)
        let count = Level.asked
        #expect(found === view)
        return count
    }

    @Test func aViewIsAskedOnce() {
        let bench = Bench()
        bench.table.setRows(Entry.many(0..<3))
        bench.table.offerRows { _ in nil }
        bench.view.selectRowIndexes([1], byExtendingSelection: false)
        #expect(asked(for: bench.view) { MainWindowController.table(in: $0) } == 24)
        #expect(asked(for: bench.view) { MainWindowController.sharingTable(in: $0) } == 24)
        #expect(asked(for: NSTableView()) { AgentPane.table(in: $0) } == 24)
        let field = NSTextField(string: "")
        #expect(asked(for: field) { AttentionTable.control(in: $0) } == 24)
    }

    /// A row that counts how often it was asked which one it is.
    private struct Line: Identifiable, Sendable {
        nonisolated(unsafe) static var asked = 0
        let name: String
        var lines: [Line] = []
        var id: String {
            Self.asked += 1
            return name
        }
    }

    @Test func aLineIsAskedOnce() {
        let deepest = Line(name: "deepest")
        let top = (0..<12).reduce(deepest) { inner, level in
            Line(name: "in \(level)", lines: [Line(name: "beside \(level)"), inner])
        }
        let table = TableController<Line>(
            name: "lines", columns: [TableColumn("name", "Name") { CellContent($0.name) }],
            children: { $0.lines }, defaults: MemoryDefaults())
        table.setRows([Line(name: "first"), top])
        #expect(table.node("deepest")?.row?.name == "deepest")  // makes the lines
        Line.asked = 0
        #expect(table.node("deepest") != nil)
        // 26 lines, and the first look among the rows of the table.
        #expect(Line.asked < 40, "asked \(Line.asked) times")
    }
}
