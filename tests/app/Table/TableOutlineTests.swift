import AppKit
import PurserKit
import Testing

@MainActor @Suite struct TableOutlineTests {
    private func split(_ id: String, _ lines: Int, payee: String = "Market") -> Entry {
        Entry(
            id: id, payee: payee,
            lines: (0..<lines).map { Entry(id: "\(id).\($0)", payee: "Line \($0)") })
    }

    private func bench(_ set: (TableController<Entry>) -> Void = { _ in }) -> Bench {
        Bench(outline: true, set: set)
    }

    private func ids(_ bench: Bench) -> [String?] {
        (0..<bench.view.numberOfRows).map { bench.table.row(atTableRow: $0)?.id }
    }

    @Test func theArrowsOpenAndCloseARow() {
        let bench = bench()
        bench.table.setRows([split("a", 2), Entry(id: "b", payee: "B")])
        bench.table.select("a", scroll: false)
        bench.press("\u{F703}", code: 124, [.function, .numericPad])
        #expect(ids(bench) == ["a", "a.0", "a.1", "b"])
        bench.press("\u{F702}", code: 123, [.function, .numericPad])
        #expect(ids(bench) == ["a", "b"])
    }

    @Test func openRowsAndASelectedLineOutliveNewRows() {
        let bench = bench()
        bench.table.setRows([split("a", 2), Entry(id: "b", payee: "B")])
        bench.table.select("a.1", scroll: false)
        #expect(ids(bench) == ["a", "a.0", "a.1", "b"])
        bench.table.setRows([Entry(id: "n", payee: "N"), split("a", 3), Entry(id: "b", payee: "B")])
        #expect(ids(bench) == ["n", "a", "a.0", "a.1", "a.2", "b"])
        #expect(bench.selected == ["a.1"])
    }

    @Test func aSelectedLineAndThePlaceComeBack() {
        let rows = (0..<40).map { split("r\($0)", 5) }
        let first = bench()
        first.table.setRows(rows)
        for row in [3, 4] { first.table.outline?.expandItem(first.table.topLine(row)) }
        first.table.select("r4.2", scroll: false)
        // The first line on screen is under the row that is opened.
        first.top = 7 * 24 + 3
        let second = bench()
        second.table.restoreState(first.table.saveState())
        second.table.setRows(rows)
        #expect(ids(second) == ids(first))
        #expect(second.selected == ["r4.2"])
        #expect(second.top == CGFloat(7 * 24 + 3))
    }

    @Test func aSelectedHeadingComesBackToo() {
        let rows = [
            Entry(id: "g", payee: "Banking", lines: [Entry(id: "a", payee: "A")], heads: true)
        ]
        let first = bench { $0.isGroup = { $0.heads } }
        first.table.setRows(rows)
        first.table.select("g", scroll: false)
        #expect(first.table.selection.isEmpty)
        let second = bench { $0.isGroup = { $0.heads } }
        second.table.restoreState(first.table.saveState())
        second.table.setRows(rows)
        #expect(second.table.selectedLines.map(\.id) == ["g"])
    }

    /// Select All reads the rows another way than a smaller selection does.
    @Test func selectAllTakesTheOpenLinesInOrder() {
        let bench = bench()
        bench.table.setRows([
            split("a", 2), split("b", 2), split("c", 1), Entry(id: "d", payee: "D"),
        ])
        bench.table.outline?.expandItem(bench.table.topLine(1))
        bench.table.outline?.expandItem(bench.table.topLine(2))
        bench.table.outline?.collapseItem(bench.table.topLine(2))
        bench.view.selectAll(nil)
        #expect(bench.selected == ["a", "b", "b.0", "b.1", "c", "d"])
        #expect(bench.selected == ids(bench).compactMap(\.self))
    }

    /// The rows are the same, what they are written with is not: `names` stands for it.
    @Test func whatIsOnScreenIsWrittenAgainWithoutNewRows() {
        final class Names { var line = "Line" }
        let names = Names()
        var asked: Set<String> = []
        let table = TableController<Entry>(
            name: "rewrite", columns: Bench.columns,
            children: { row in
                asked.insert(row.id)
                return row.lines?.map { line in
                    Entry(id: line.id, payee: line.payee.replacing("Line", with: names.line))
                }
            }, defaults: MemoryDefaults())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 424), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = table
        window.setContentSize(NSSize(width: 640, height: 424))
        window.layoutIfNeeded()
        table.setRows([split("a", 2)] + (0..<500).map { split("s\($0)", 2) })
        table.outline?.expandItem(table.topLine(0))
        window.layoutIfNeeded()
        table.table.selectRowIndexes([1], byExtendingSelection: false)
        func payee(_ row: Int) -> String? {
            let column = table.table.column(withIdentifier: .init("payee"))
            let cell = table.table.view(atColumn: column, row: row, makeIfNecessary: true)
            return (cell as? TableCellView)?.text
        }
        #expect(payee(1) == "Line 0")

        names.line = "Zeile"
        asked = []
        table.rewrite()
        #expect(payee(1) == "Zeile 0" && payee(2) == "Zeile 1")
        #expect(table.selection.map(\.id) == ["a.0"])
        #expect(!asked.contains("s400"), "a row that is not on screen was looked at")
    }

    /// The selected rows are kept until they change: by what is selected, by the rows themselves or
    /// by which rows are open, even where the numbers of the selected lines are the same.
    @Test func theSelectionIsNeverAnEarlierOne() {
        let bench = bench()
        bench.table.setRows([split("a", 2), split("b", 2), Entry(id: "c", payee: "C")])
        let outline = bench.table.outline
        outline?.expandItem(bench.table.topLine(0))
        bench.view.selectAll(nil)
        #expect(bench.selected == ["a", "a.0", "a.1", "b", "c"])
        let lines = bench.view.selectedRowIndexes
        bench.table.applying {
            outline?.collapseItem(bench.table.topLine(0))
            outline?.expandItem(bench.table.topLine(1))
        }
        bench.view.selectAll(nil)
        #expect(bench.view.selectedRowIndexes == lines)
        #expect(bench.selected == ["a", "b", "b.0", "b.1", "c"])

        bench.table.setRows([
            split("a", 2, payee: "Other"), split("b", 2), Entry(id: "c", payee: "C"),
        ])
        #expect(bench.table.selection.first?.payee == "Other")
        bench.table.setRows([split("b", 2), Entry(id: "c", payee: "C")])
        #expect(bench.selected == ["b", "b.0", "b.1", "c"])
    }

    /// The page asks for the total of a large selection by what is left out of it, and a new row is.
    @Test func thePageHearsOfARowThatCameBesideALargeSelection() {
        var heard: [Int] = []
        let bench = bench { $0.onSelect = { heard.append($0.count) } }
        bench.table.setPage(Entry.many(0..<300), at: 0, total: 300)
        bench.view.selectAll(nil)
        #expect(heard == [300])
        let new = Entry(id: "new", payee: "New")
        bench.table.setPage([new] + Entry.many(0..<300), at: 0, total: 301)
        #expect(heard == [300, 300])
        #expect(!bench.selected.contains("new"))
    }

    @Test func anOpenRowOutlivesAnotherOrder() {
        let bench = bench { $0.onSort = { _, _ in } }
        bench.table.setPage([split("a", 2)] + Entry.many(0..<199), at: 0, total: 400)
        bench.table.select("a.0", scroll: false)
        bench.table.sort(by: "payee")
        #expect(bench.view.numberOfRows == 400)
        bench.table.setPage(Entry.many(0..<199) + [split("a", 2)], at: 0, total: 400)
        #expect(bench.view.numberOfRows == 402)
        #expect(bench.selected == ["a.0"])
        #expect(bench.view.selectedRow == 200)
    }

    @Test func aRowThatBecomesASplitCanBeOpened() {
        let bench = bench()
        bench.table.setRows([Entry(id: "a", payee: "Market")])
        bench.table.setRows([split("a", 2)])
        let node = bench.table.topLine(0)
        #expect(bench.table.outline?.isExpandable(node) == true)
        bench.table.outline?.expandItem(node)
        #expect(ids(bench) == ["a", "a.0", "a.1"])
        bench.table.setRows([Entry(id: "a", payee: "Market")])
        #expect(ids(bench) == ["a"])
    }

    /// Reading a line again lays the whole outline out: a page does it for its splits only, and a
    /// scroll through a long register stays smooth.
    @Test func aPageFillsItsLinesWithoutReadingThemAgain() {
        let bench = bench()
        bench.table.setPage(Entry.many(0..<4), at: 0, total: 40)
        let reads = LineReads()
        reads.bridge = bench.table.bridge
        // It reads everything of a new source at once.
        bench.table.outline?.dataSource = reads
        bench.settle()
        reads.rows = []
        var page = Entry.many(4..<12)
        page[2] = split("s", 2)
        bench.table.setPage(page, at: 4, total: 40)
        #expect(reads.rows == ["s"])
        #expect(bench.text(5, "payee") == "Payee 5")
        #expect(bench.table.outline?.isExpandable(bench.table.topLine(5)) == false)
        bench.table.outline?.expandItem(bench.table.topLine(6))
        #expect(ids(bench)[4..<10] == ["t4", "t5", "s", "s.0", "s.1", "t7"])
    }

    /// To find its place again the table must not go through every line above it: far down a long
    /// register, each change that arrives would hold up a scroll.
    @Test func aRowAddedAboveMakesNoLinesForTheRowsInBetween() {
        let bench = bench()
        bench.table.setPage(Entry.many(0..<5_000), at: 0, total: 5_000)
        bench.table.scroll(toY: 3_000 * bench.table.lineHeight)
        bench.settle()
        let top = bench.table.scrollAnchor().lines.first?.path
        let new = [Entry(id: "new", payee: "New")] + Entry.many(0..<199)
        bench.table.setPage(new, at: 0, total: 5_001)
        #expect(bench.table.made.count { $0 != nil } < 1_000)
        #expect(top != nil && bench.table.scrollAnchor().lines.first?.path == top)
    }

    /// After one new row every page that was read comes again with its rows one place further down.
    /// The lines on the screen are filled anew, not made anew.
    @Test(arguments: [false, true]) func aPageWhoseRowsMovedKeepsTheLinesOnScreen(outline: Bool) {
        let bench = Bench(outline: outline)
        for start in [0, 200] {
            bench.table.setPage(Entry.many(start..<start + 200), at: start, total: 1_000)
        }
        bench.table.scroll(toY: 300 * bench.table.lineHeight)
        bench.settle()
        let line = bench.view.rowView(atRow: 305, makeIfNecessary: false)
        bench.table.setPage(
            [Entry(id: "new", payee: "New")] + Entry.many(0..<199), at: 0, total: 1_001)
        bench.table.setPage(Entry.many(199..<399), at: 200, total: 1_001)
        bench.settle()
        #expect(line != nil && bench.view.rowView(atRow: 305, makeIfNecessary: false) === line)
        #expect(bench.text(305, "payee") == "Payee 304")
        #expect(bench.top == 301 * bench.table.lineHeight)
    }

    /// Whatever comes, goes and moves between two pages, the table shows what its rows say.
    @Test(arguments: [1, 2, 3, 4, 5, 6]) func theLinesAreTheRowsWhateverArrives(seed: UInt64) {
        var chance = Chance(seed: seed)
        let bench = Bench(outline: seed.isMultiple(of: 2))
        var made = 700
        func entry(_ number: Int) -> Entry {
            number.isMultiple(of: 7) ? split("t\(number)", 2) : Entry.many(number..<number + 1)[0]
        }
        var list = (0..<made).map(entry)
        func read(_ page: Int) {
            let rows = list[min(page * 200, list.count)..<min(page * 200 + 200, list.count)]
            bench.table.setPage(Array(rows), at: page * 200, total: list.count)
        }
        read(0)
        for turn in 0..<80 {
            let selected = Set(bench.selected)
            let all = Int.random(in: 0..<5, using: &chance)
            if all == 0 { list.remove(at: Int.random(in: 0..<list.count, using: &chance)) }
            if all == 1 {
                list.insert(entry(made), at: Int.random(in: 0...list.count, using: &chance))
                made += 1
            }
            if all == 2 {
                let row = list.remove(at: Int.random(in: 0..<list.count, using: &chance))
                list.insert(row, at: Int.random(in: 0...list.count, using: &chance))
            }
            read(Int.random(in: 0..<4, using: &chance))
            #expect(Set(bench.selected).isSubset(of: selected))
            check(bench)
            if turn.isMultiple(of: 5) {
                bench.top = CGFloat(Int.random(in: 0..<list.count, using: &chance) * 24)
                let line = bench.view.rows(in: bench.view.visibleRect).location + 2
                bench.view.selectRowIndexes([line], byExtendingSelection: false)
            }
        }
        // Twice: a page whose rows moved leaves the ones before it in doubt.
        for page in [0, 1, 2, 3, 0, 1, 2, 3] { read(page) }
        #expect(bench.table.rows.isComplete)
        #expect(ids(bench) == list.map(\.id))
        check(bench)
    }

    private func check(_ bench: Bench) {
        let (table, view) = (bench.table, bench.view)
        bench.settle()
        #expect(view.numberOfRows == table.rows.count)
        let lines = view.rows(in: view.visibleRect)
        for line in lines.location..<lines.location + lines.length {
            let row = table.rows[line]
            #expect(bench.text(line, "payee") == row?.payee ?? "")
            guard let row else { continue }
            #expect(table.node(row.id)?.index == line)
            #expect(table.row(atTableRow: line)?.id == row.id)
            if let outline = table.outline {
                #expect(outline.isExpandable(outline.item(atRow: line)) == (row.lines != nil))
            }
        }
        for line in view.selectedRowIndexes {
            #expect(table.rows[line].map { bench.selected.contains($0.id) } ?? true)
        }
    }

    @Test func aHeadingCanBeFoldedAndIsNeverSelectedWork() {
        let bench = bench { $0.isGroup = { $0.heads } }
        var cash = split("g", 2, payee: "Cash")
        cash.heads = true
        bench.table.setRows([cash])
        bench.view.selectRowIndexes([0], byExtendingSelection: false)
        #expect(bench.view.selectedRowIndexes == [0])
        #expect(bench.selected.isEmpty)
        #expect(bench.table.statusLine.text == "2 rows")
        bench.table.outline?.expandItem(bench.table.topLine(0))
        bench.view.selectAll(nil)
        #expect(bench.selected == ["g.0", "g.1"])
    }

    @Test func theColumnOfTheTrianglesCannotBeHidden() {
        let bench = bench()
        #expect(bench.table.columnChoices.first { $0.id == "payee" }?.canHide == false)
        #expect(bench.table.columnChoices.first { $0.id == "date" }?.canHide == true)
    }

    private func tree(_ accounts: [String], bank: String = "Bank") -> [Entry] {
        [
            Entry(
                id: "c", payee: "Connection",
                lines: [
                    Entry(id: "b", payee: bank, lines: accounts.map { Entry(id: $0, payee: $0) })
                ])
        ]
    }

    @Test func aLineTwoLevelsDownComesAndGoes() {
        let bench = bench { $0.openPaths = [["c"], ["c", "b"]] }
        bench.table.setRows(tree(["x", "y"]))
        #expect(ids(bench) == ["c", "b", "x", "y"])
        bench.table.select("y", scroll: false)
        bench.table.setRows(tree(["w", "x", "y"]))
        #expect(ids(bench) == ["c", "b", "w", "x", "y"])
        #expect(bench.selected == ["y"])
        bench.table.setRows(tree(["w"]))
        #expect(ids(bench) == ["c", "b", "w"])
        #expect(bench.selected.isEmpty)
        // What a line says changes in its place.
        bench.table.setRows(tree(["w"], bank: "Another"))
        #expect(bench.text(1, "payee") == "Another")
    }
}

/// Notes which rows the outline reads: it asks of each whether it opens.
@MainActor private final class LineReads: NSObject, NSOutlineViewDataSource {
    weak var bridge: TableBridge?
    var rows: Set<String> = []

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        bridge?.outlineView(outlineView, numberOfChildrenOfItem: item) ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        bridge?.outlineView(outlineView, child: index, ofItem: item) ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        if let row = (item as? RowNode<Entry>)?.row { rows.insert(row.id) }
        return bridge?.outlineView(outlineView, isItemExpandable: item) ?? false
    }
}
