import AppKit
import PurserKit
import SwiftUI
import Testing

@MainActor @Suite struct TableControllerTests {
    // MARK: Paging

    @Test func rowsAreReadAsTheyComeIntoView() {
        var asked: [Range<Int>] = []
        let bench = Bench { $0.onNeedRows = { asked.append($0) } }
        bench.table.setPage(Entry.many(0..<50), at: 0, total: 50_000)
        #expect(asked == [50..<200, 200..<400])
        #expect(bench.view.numberOfRows == 50_000)
        #expect(bench.text(60, "payee") == "")

        bench.table.setPage(Entry.many(50..<200), at: 50, total: 50_000)
        #expect(bench.text(60, "payee") == "Payee 60")
        bench.table.setPage(Entry.many(200..<400), at: 200, total: 50_000)
        #expect(asked.count == 2)

        bench.top = 30_000 * 24
        #expect(asked.dropFirst(2) == [30_000..<30_200, 30_200..<30_400])
        // On the way back nothing more is asked while two reads are open.
        bench.top = 10_000 * 24
        #expect(asked.count == 4)
        bench.table.setPage(Entry.many(30_000..<30_200), at: 30_000, total: 50_000)
        #expect(asked.last == 10_000..<10_200)
    }

    @Test func aFailedReadIsAskedForAgainOnTheNextScroll() {
        var asked: [Range<Int>] = []
        let bench = Bench { $0.onNeedRows = { asked.append($0) } }
        bench.table.setPage(Entry.many(0..<200), at: 0, total: 400)
        #expect(asked == [200..<400])
        bench.table.rowsNotRead(200..<400)
        #expect(asked.count == 1)
        bench.top = 100
        #expect(asked == [200..<400, 200..<400])
    }

    @Test func anEmptyAnswerIsNotAskedForForEver() {
        var count = 0
        let bench = Bench()
        bench.table.onNeedRows = { [weak table = bench.table] range in
            count += 1
            if count < 100 { table?.setPage([], at: range.lowerBound, total: 400) }
        }
        bench.table.setPage(Entry.many(0..<200), at: 0, total: 400)
        #expect(count < 5)
    }

    // MARK: Selection and place

    @Test func newRowsKeepTheSelectionAndThePlace() {
        let bench = Bench()
        bench.table.setRows(Entry.many(0..<500))
        bench.table.select("t210", scroll: true)
        bench.top = 200 * 24 + 7
        let new = [Entry(id: "a", payee: "A"), Entry(id: "b", payee: "B")] + Entry.many(0..<500)
        bench.table.setRows(new)
        #expect(bench.selected == ["t210"])
        #expect(bench.view.selectedRow == 212)
        #expect(bench.top == CGFloat(202 * 24 + 7))
    }

    @Test func selectedRowsThatWereNeverOnScreenStaySelected() {
        let bench = Bench()
        bench.table.setRows(Entry.many(0..<500))
        bench.view.selectRowIndexes(IndexSet(100..<400), byExtendingSelection: false)
        bench.table.setRows([Entry(id: "new", payee: "New")] + Entry.many(0..<500))
        #expect(bench.view.selectedRowIndexes == IndexSet(101..<401))
    }

    @Test func atTheTopNewRowsAreSeen() {
        let bench = Bench()
        bench.table.setRows(Entry.many(0..<100))
        bench.table.setRows([Entry(id: "new", payee: "New")] + Entry.many(0..<100))
        #expect(bench.top == bench.table.topOffset)
        #expect(bench.text(0, "payee") == "New")
    }

    @Test func aRemovedRowLeavesTheSelectionAndThePageIsTold() {
        var told: [[String]] = []
        let bench = Bench { $0.onSelect = { told.append($0.map(\.id)) } }
        bench.table.setRows(Entry.many(0..<5))
        bench.view.selectRowIndexes([1, 3], byExtendingSelection: false)
        bench.table.setRows(Entry.many(0..<3))
        #expect(bench.selected == ["t1"])
        #expect(told == [["t1", "t3"], ["t1"]])
    }

    @Test func aRowSelectedBeforeItsPageArrivesIsSelectedThen() {
        let bench = Bench()
        bench.table.setPage(Entry.many(0..<200), at: 0, total: 1_000)
        bench.table.select("t450", scroll: true)
        #expect(bench.selected.isEmpty)
        bench.table.setPage(Entry.many(400..<600), at: 400, total: 1_000)
        #expect(bench.selected == ["t450"])
        #expect(bench.view.rows(in: bench.view.visibleRect).contains(450))
    }

    @Test func anotherOrderKeepsTheSelectedRowsUntilTheyArrive() {
        let bench = Bench { $0.onSort = { _, _ in } }
        bench.table.setPage(Entry.many(0..<200), at: 0, total: 1_000)
        bench.table.select("t3", scroll: false)
        bench.table.sort(by: "payee")
        #expect(bench.selected == ["t3"])
        #expect(bench.view.selectedRowIndexes.isEmpty)
        #expect(!bench.table.canCopy)
        bench.table.setPage(Entry.many(0..<200).reversed(), at: 200, total: 1_000)
        #expect(bench.view.selectedRowIndexes == [396])
        #expect(bench.table.canCopy)
    }

    @Test func selectAllInAPartlyReadListIsEveryRowButTheOnesTakenOut() {
        let bench = Bench()
        bench.table.setPage(Entry.many(0..<200), at: 0, total: 50_000)
        bench.view.selectAll(nil)
        #expect(bench.table.everyRowExcept == [])
        #expect(bench.table.selectedCount == 50_000)
        #expect(bench.table.statusLine.text.contains("50,000 selected"))
        #expect(!bench.table.canCopy)

        bench.view.deselectRow(7)
        #expect(bench.table.everyRowExcept == ["t7"])
        bench.table.setPage(Entry.many(200..<400), at: 200, total: 50_001)
        #expect(bench.table.selectedCount == 50_000)
        #expect(!bench.view.selectedRowIndexes.contains(7))

        bench.view.selectRowIndexes([1], byExtendingSelection: false)
        #expect(bench.table.everyRowExcept == nil)
        #expect(bench.selected == ["t1"])
    }

    @Test func selectAllIsAnOrdinarySelectionOnceEveryRowIsRead() {
        let bench = Bench()
        bench.table.setPage(Entry.many(0..<200), at: 0, total: 300)
        bench.view.selectAll(nil)
        bench.view.deselectRow(3)
        #expect(!bench.table.canCopy)
        bench.table.setPage(Entry.many(200..<300), at: 200, total: 300)
        #expect(bench.table.everyRowExcept == nil)
        #expect(bench.selected.count == 299)
        #expect(bench.table.canCopy)
    }

    // MARK: Right-click

    @Test func aRightClickOutsideTheSelectionActsOnItsRowAlone() {
        var acted: [[String]] = []
        let bench = Bench {
            $0.rowMenu = {
                acted.append($0.map(\.id))
                return NSMenu()
            }
        }
        bench.table.setRows(Entry.many(0..<10))
        bench.view.selectRowIndexes([1, 2], byExtendingSelection: false)
        #expect(bench.rightClick(5) != nil)
        #expect(bench.rightClick(2) != nil)
        #expect(acted == [["t5"], ["t1", "t2"]])
        #expect(bench.view.selectedRowIndexes == [1, 2])
    }

    @Test func moreShowsOnTheSelectedRowOnly() {
        let bench = Bench { $0.rowMenu = { _ in NSMenu() } }
        bench.table.setRows(Entry.many(0..<4))
        bench.settle()
        func shown() -> [Int] {
            (0..<4).filter {
                let view = bench.view.view(
                    atColumn: bench.view.column(withIdentifier: .moreColumn), row: $0,
                    makeIfNecessary: true)
                return (view as? TableMoreView)?.button?.isHidden == false
            }
        }
        #expect(shown().isEmpty)
        bench.table.select("t2", scroll: false)
        #expect(shown() == [2])
    }

    @Test func moreIsAButtonForVoiceOverOnEveryRow() throws {
        var asked: [String] = []
        let bench = Bench {
            $0.rowMenu = { rows in
                asked += rows.map(\.id)
                return nil
            }
        }
        bench.table.setRows(Entry.many(0..<4))
        bench.settle()
        let column = bench.view.column(withIdentifier: .moreColumn)
        let cell = try #require(
            bench.view.view(atColumn: column, row: 3, makeIfNecessary: true) as? TableMoreView)
        #expect(cell.accessibilityLabel() == "More Actions")
        asked = []
        #expect(cell.accessibilityPerformPress())
        #expect(asked == ["t3"])
    }

    // MARK: Copy and CSV

    @Test func copyTakesTheColumnsAsTheyAreShown() async throws {
        let bench = Bench()
        bench.table.setRows([
            Entry(id: "a", payee: "=Risky", amount: "-5.00"), Entry(id: "b", payee: "Plain"),
        ])
        bench.view.moveColumn(1, toColumn: 0)
        bench.view.selectAll(nil)
        let copied = TableText.tabSeparated(bench.table.cells(of: bench.table.selection))
        #expect(copied == "'=Risky\t2026-12-01\t-5.00\nPlain\t2026-12-01\t-1.00")
        bench.table.toggleColumn("date")
        let offer = try #require(bench.table.taken.flatMap(bench.table.offer))
        #expect(
            try ReportFile.csv(await offer.read { _ in }, showsMemos: false)
                == "\u{FEFF}Payee,Amount\r\n'=Risky,-5.00\r\nPlain,-1.00\r\n")
    }

    @Test func aDragIsOneFileForTheWholeSelection() async throws {
        let bench = Bench { $0.exportName = "Harbor/Checking" }
        bench.table.setRows(Entry.many(0..<5))
        bench.view.selectRowIndexes([1, 2], byExtendingSelection: false)
        let drag = try #require(bench.table.dragWriter(forRow: 1) as? TableDrag)
        #expect(bench.table.dragWriter(forRow: 2) is NSPasteboardItem)
        #expect(drag.writer.fileName == "Harbor-Checking.csv")
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).csv")
        defer { try? FileManager.default.removeItem(at: url) }
        let failure = await withCheckedContinuation { done in
            drag.writer.filePromiseProvider(drag, writePromiseTo: url) {
                done.resume(returning: $0?.localizedDescription)
            }
        }
        #expect(failure == nil)
        #expect(
            try String(decoding: Data(contentsOf: url), as: UTF8.self)
                == "\u{FEFF}Date,Payee,Amount\r\n2026-12-01,Payee 1,-1.50\r\n"
                + "2026-12-01,Payee 2,-2.50\r\n")
        // A row outside the selection goes alone.
        let single = try #require(bench.table.dragWriter(forRow: 4) as? TableDrag)
        #expect(
            single.pasteboardPropertyList(forType: .string) as? String
                == "2026-12-01\tPayee 4\t-4.50")
    }

    /// The system asks for each selected row in turn.
    @Test(.timeLimit(.minutes(1))) func aLargeSelectionStartsToDragAtOnce() async {
        let bench = Bench()
        bench.table.setRows(Entry.many(0..<20_000))
        bench.view.selectAll(nil)
        let start = ContinuousClock.now
        let files = (0..<20_000).filter { bench.table.dragWriter(forRow: $0) is TableDrag }
        #expect(files == [0])
        #expect(ContinuousClock.now - start < .seconds(20))
        // The next drag looks again.
        await Task.yield()
        bench.view.selectRowIndexes([5, 6], byExtendingSelection: false)
        #expect(bench.table.dragWriter(forRow: 5) is TableDrag)
    }

    // MARK: The top

    /// Below the header, which lies over the rows: how far down the first row starts.
    private func firstRowIsWhole(_ bench: Bench) -> Bool {
        bench.settle()
        guard let header = bench.view.headerView else { return false }
        let row = bench.view.convert(bench.view.rect(ofRow: 0), to: nil)
        return abs(row.maxY - header.convert(header.bounds, to: nil).minY) < 1
    }

    @Test(arguments: [false, true]) func theFirstRowStartsBelowTheHeader(outline: Bool) {
        let bench = Bench(outline: outline)
        bench.table.setRows(Entry.many(0..<100))
        #expect(firstRowIsWhole(bench))
        bench.table.setRows(Entry.many(0..<120))
        #expect(firstRowIsWhole(bench))
        bench.table.setPage(Entry.many(50..<80), at: 0, total: 300)
        #expect(firstRowIsWhole(bench))
        bench.table.linesPerRow = 2
        #expect(firstRowIsWhole(bench))
        bench.table.sort(by: "payee")
        #expect(firstRowIsWhole(bench))
        // Rows given before the table is on screen, as a page that is opened again has them.
        let early = Bench(outline: outline) { $0.setRows(Entry.many(0..<100)) }
        #expect(firstRowIsWhole(early))
    }

    // MARK: Words

    @Test func aLabelIsReadAndShowsItsWholeTextWhenCut() {
        let label = TableLabel(frame: NSRect(x: 0, y: 0, width: 300, height: 16))
        let words = "Harbor Market, weekly groceries"
        label.show(words, font: .systemFont(ofSize: 13))
        #expect(label.accessibilityRole() == .staticText)
        #expect(label.accessibilityValue() as? String == words)
        #expect(label.toolTip == nil)
        label.setFrameSize(NSSize(width: 80, height: 16))
        #expect(label.toolTip == words)
        label.setFrameSize(NSSize(width: 300, height: 16))
        #expect(label.toolTip == nil)
        #expect(label.intrinsicContentSize.width < 300)
        // Without room even for the "…" nothing is drawn, or it would lie over the next column.
        for width in [0, 3, 6] as [CGFloat] {
            label.setFrameSize(NSSize(width: width, height: 16))
            #expect(label.shown == nil)
        }
    }

    // MARK: Columns and sort

    /// A table whose second column fits its figures, as the register's amounts do.
    private func fitting(_ defaults: MemoryDefaults) -> TableController<Entry> {
        var figures = TableColumn<Entry>("figure", "Figure", kind: .amount) {
            CellContent($0.payee)
        }
        figures.width = 96
        figures.fit = ColumnFit(most: 140) { $0.map(\.payee) }
        let table = TableController(
            name: "fitting",
            columns: [
                TableColumn("words", "Words") { CellContent($0.payee) }, figures,
                TableColumn("note", "Note") { CellContent($0.payee) },
            ], defaults: defaults)
        table.view.setFrameSize(NSSize(width: 640, height: 400))
        table.view.layoutSubtreeIfNeeded()
        return table
    }

    @Test func aColumnFitsTheFiguresReadSoFar() throws {
        let defaults = MemoryDefaults()
        func entries(_ figure: String) -> [Entry] {
            var entry = Entry.many(0..<1)[0]
            entry.payee = figure
            return [entry]
        }
        let table = fitting(defaults)
        let column = table.table.tableColumns[1]
        table.setPage(entries("$1.00"), at: 0, total: 3)
        #expect(column.width == 96, "never less than usual")
        table.setPage(entries("+$8,425,000.00"), at: 1, total: 3)
        let grown = column.width
        #expect(grown > 96 && grown < 140)
        #expect(table.table.frame.width <= 640.5, "the words gave the room")
        table.setPage(entries("$2.00"), at: 2, total: 3)
        #expect(column.width == grown, "it does not move with every page")
        table.setPage(entries("+$8,425,000,000,000.00"), at: 2, total: 3)
        #expect(column.width == 140)
        // What it found is no choice of the person's, whatever else they arrange.
        table.toggleColumn("note")
        let next = fitting(defaults)
        #expect(next.table.tableColumns[1].width == 96)
        next.setRows(entries("+$8,425,000.00"))
        #expect(next.table.tableColumns[1].width == grown)
        next.table.tableColumns[1].width = 70
        next.setRows(entries("+$8,425,000,000.00"))
        #expect(next.table.tableColumns[1].width == 70)
        let last = fitting(defaults)
        last.setRows(entries("+$8,425,000,000.00"))
        #expect(last.table.tableColumns[1].width == 70)
        // The same in a window that comes back.
        let window = fitting(MemoryDefaults())
        window.restoreState(last.saveState())
        window.setRows(entries("+$8,425,000,000.00"))
        #expect(window.table.tableColumns[1].width == 70)
    }

    @Test func columnsAndSortAreRememberedUnderTheName() {
        let defaults = MemoryDefaults()
        do {
            let bench = Bench(defaults: defaults)
            bench.table.setRows(Entry.many(0..<3))
            bench.view.moveColumn(2, toColumn: 0)
            bench.view.tableColumns[1].width = 143
            bench.table.toggleColumn("note")
            bench.table.toggleColumn("payee")
            bench.table.sort(by: "amount")
            let again = Bench(defaults: defaults)
            #expect(
                again.view.tableColumns.map(\.identifier.rawValue)
                    == ["amount", "date", "payee", "note"])
            #expect(again.view.tableColumns[1].width == 143)
            #expect(again.view.tableColumns.map(\.isHidden) == [false, false, true, false])
            #expect(again.table.sort == TableSort(column: "amount", ascending: false))
            #expect(again.view.sortDescriptors.first?.key == "amount")
            let other = Bench(name: "other", defaults: defaults)
            #expect(other.table.sort == nil)
        }
    }

    @Test func aColumnThatAnUpdateAddsTakesItsPlace() {
        let layout = TableLayout(order: ["b", "a", "gone"])
        #expect(layout.arranged(["a", "b", "new", "c"]) == ["b", "new", "c", "a"])
        #expect(TableLayout().arranged(["a", "b"]) == ["a", "b"])
    }

    @Test func theLastColumnCannotBeHidden() {
        let bench = Bench()
        bench.table.toggleColumn("date")
        bench.table.toggleColumn("payee")
        bench.table.toggleColumn("amount")
        #expect(bench.view.tableColumns.map(\.isHidden) == [true, true, false, true])
    }

    @Test func thePageIsToldOfASortAndGivesTheRows() {
        var told: [String] = []
        let bench = Bench { $0.onSort = { told.append("\($0) \($1)") } }
        bench.table.setRows(Entry.many(0..<3))
        bench.table.sort(by: "date")
        bench.table.sort(by: "date")
        bench.table.sort(by: "payee")
        #expect(told == ["date false", "date true", "payee true"])
        #expect(bench.text(0, "payee") == "Payee 0")
    }

    @Test func theTableSortsWhenEveryRowIsLoaded() {
        let bench = Bench()
        bench.table.setRows([
            Entry(id: "a", payee: "Item 10", amount: "-20.00"),
            Entry(id: "b", payee: "item 9", amount: "3.10"),
            Entry(id: "c", payee: "Item 1", amount: "3.09"),
        ])
        func order() -> [String?] { (0..<3).map { bench.table.row(atTableRow: $0)?.id } }
        bench.table.sort(by: "amount")
        #expect(order() == ["b", "c", "a"])
        bench.table.sort(by: "amount")
        #expect(order() == ["a", "c", "b"])
        bench.table.sort(by: "payee")
        #expect(order() == ["c", "b", "a"])
    }

    @Test func groupsKeepTheirPlaceAndTheirRows() {
        let bench = Bench { $0.isGroup = { $0.heads } }
        bench.table.setRows([
            Entry(id: "g1", payee: "Cash", heads: true), Entry(id: "b", payee: "B"),
            Entry(id: "a", payee: "A"), Entry(id: "g2", payee: "Cards", heads: true),
            Entry(id: "d", payee: "D"), Entry(id: "c", payee: "C"),
        ])
        bench.table.sort(by: "payee")
        #expect(
            (0..<6).map { bench.table.row(atTableRow: $0)?.id } == ["g1", "a", "b", "g2", "c", "d"])
        #expect(bench.table.statusLine.text == "4 rows")
        bench.view.selectAll(nil)
        #expect(bench.selected == ["a", "b", "c", "d"])
    }

    // MARK: Foot, empty state, glow, VoiceOver, saved state

    @Test func theTotalStaysLastAndIsNotCounted() {
        let bench = Bench { $0.isTotal = { $0.id == "total" } }
        let total = Entry(id: "total", payee: "A total", amount: "-3.00")
        bench.table.setRows(Entry.many(1..<3) + [total])
        for column in ["payee", "payee", "amount"] {
            bench.table.sort(by: column)
            #expect(bench.text(2, "payee") == "A total")
        }
        #expect(bench.table.statusLine.text == "2 rows")
        bench.view.selectRowIndexes([2], byExtendingSelection: false)
        #expect(bench.selected == ["total"])
    }

    @Test func theStatusLineCountsAndAddsThePagesWords() {
        let bench = Bench {
            $0.rowWords = ("transaction", "transactions")
            $0.statusText = { $0.isEmpty ? "" : "-$3.00" }
        }
        bench.table.setRows(Entry.many(0..<1))
        #expect(bench.table.statusLine.text == "1 transaction")
        bench.table.setRows(Entry.many(0..<1_200))
        bench.view.selectRowIndexes([0, 1], byExtendingSelection: false)
        #expect(bench.table.statusLine.text == "1,200 transactions · 2 selected · -$3.00")
    }

    @Test func theEmptyStateLastsAsLongAsThereAreNoRows() {
        let bench = Bench()
        bench.table.show(empty: "No transactions match.")
        #expect(!bench.table.emptyView.isHidden)
        bench.table.setRows(Entry.many(0..<1))
        #expect(bench.table.emptyView.isHidden)
        bench.table.setRows([])
        #expect(!bench.table.emptyView.isHidden)
    }

    @Test(arguments: [false, true]) func aChangedRowGlowsAndThenDoesNot(reduced: Bool) async throws
    {
        let bench = Bench(glow: .milliseconds(80), reduced: reduced)
        bench.table.setRows(Entry.many(0..<3))
        bench.settle()
        func row() throws -> TableRowView {
            try #require(bench.view.rowView(atRow: 1, makeIfNecessary: true) as? TableRowView)
        }
        bench.table.glow(["t1"])
        #expect(try row().isGlowing)
        #expect(try row().fades == !reduced)
        #expect(
            (bench.view.rowView(atRow: 0, makeIfNecessary: true) as? TableRowView)?.isGlowing
                == false)
        #expect(try await happens { try !row().isGlowing })
    }

    @Test func aRowReadsAsThePagesSentence() {
        let bench = Bench { $0.spoken = { "\($0.payee), \($0.amount)" } }
        bench.table.setPage(Entry.many(0..<1), at: 0, total: 2)
        let labels = (0..<2).map { bench.cell($0, "payee")?.accessibilityLabel() }
        #expect(labels == ["Payee 0, -0.50", "Loading"])
    }

    @Test func aSavedStateHoldsNoWordsAndComesBackWithThePages() {
        let first = Bench()
        first.table.setRows(Entry.many(0..<1_000))
        first.table.select("t505", scroll: true)
        first.table.toggleColumn("date")
        first.top = 500 * 24 + 5
        let data = first.table.saveState()
        #expect(!String(decoding: data, as: UTF8.self).contains("Payee"))

        var asked: [Range<Int>] = []
        let second = Bench { $0.onNeedRows = { asked.append($0) } }
        second.table.restoreState(data)
        second.table.setPage(Entry.many(0..<50), at: 0, total: 1_000)
        #expect(asked.contains(400..<600))
        second.table.setPage(Entry.many(400..<600), at: 400, total: 1_000)
        #expect(second.selected == ["t505"])
        #expect(second.top == CGFloat(500 * 24 + 5))
        #expect(second.view.tableColumns[0].isHidden)
    }

    /// A window can be closed, or the app quit, before its rows are read.
    @Test func whatIsStillToComeIsSavedAgain() {
        let first = Bench()
        first.table.setRows(Entry.many(0..<1_000))
        first.table.select("t505", scroll: true)
        first.top = 500 * 24 + 5
        let data = first.table.saveState()

        let second = Bench { $0.onNeedRows = { _ in } }
        second.table.restoreState(data)
        let third = Bench()
        third.table.restoreState(second.table.saveState())
        third.table.setRows(Entry.many(0..<1_000))
        #expect(third.selected == ["t505"])
        #expect(third.top == CGFloat(500 * 24 + 5))
    }

    @Test func aShorterListOpensAtItsNearestPlace() {
        let first = Bench()
        first.table.setRows(Entry.many(0..<1_000))
        first.table.select("t505", scroll: true)
        first.top = 500 * 24
        let data = first.table.saveState()

        let second = Bench()
        second.table.restoreState(data)
        second.table.setRows(Entry.many(0..<100))
        #expect(second.selected.isEmpty)
        let end = second.view.frame.height - second.table.scrollView.contentView.bounds.height
        #expect(end > 0 && second.top == end)
    }

    @Test func theWholeListIsSelectedAgain() {
        let first = Bench { $0.onNeedRows = { _ in } }
        first.table.setPage(Entry.many(0..<200), at: 0, total: 1_000)
        first.view.selectAll(nil)
        #expect(first.table.selectedCount == 1_000)
        let data = first.table.saveState()

        let second = Bench { $0.onNeedRows = { _ in } }
        second.table.restoreState(data)
        second.table.setPage(Entry.many(0..<200), at: 0, total: 1_000)
        #expect(second.table.selectedCount == 1_000 && second.table.everyRowExcept == [])
    }

    // MARK: Preview

    /// A popover that changes size once it is open no longer points at its row.
    @Test func aPreviewHasItsSizeBeforeItOpens() throws {
        let bench = Bench()
        bench.table.setRows(Entry.many(0..<20))
        let details = NSHostingController(rootView: Color.clear.frame(width: 300, height: 170))
        #expect(details.view.frame.size != NSSize(width: 300, height: 170))
        bench.table.showPreview(details, for: "t3")
        let popover = try #require(bench.table.preview)
        #expect(popover.contentSize == NSSize(width: 300, height: 170))
        popover.close()
    }

    @Test func aPlaceTheListIsTooShortForYetIsFoundLater() async {
        let first = Bench()
        first.table.setRows(Entry.many(0..<40))
        first.top = 24 * 10 + 6
        let saved = first.table.saveState()
        // A window that is still so tall that there is nothing to scroll.
        let second = Bench()
        second.window.setContentSize(NSSize(width: 640, height: 1300))
        second.settle()
        second.table.restoreState(saved)
        second.table.setRows(Entry.many(0..<40))
        second.settle()
        #expect(second.top != first.top)
        #expect(second.table.saveState() == saved || second.table.awaited.scroll != nil)
        second.window.setContentSize(NSSize(width: 640, height: 424))
        second.settle()
        #expect(await happens { second.top == first.top })
        #expect(second.table.awaited.scroll == nil)
    }

    @Test func aPersonWhoScrollsStaysWhereTheyAre() {
        let bench = Bench()
        bench.table.setRows(Entry.many(0..<40))
        bench.top = 24 * 30
        let saved = bench.table.saveState()
        let next = Bench()
        next.table.restoreState(saved)
        next.table.setRows(Entry.many(0..<25))
        #expect(next.table.awaited.scroll != nil)
        NotificationCenter.default.post(
            name: NSScrollView.didLiveScrollNotification, object: next.table.scrollView)
        next.top = 48
        next.table.setRows(Entry.many(0..<40))
        #expect(next.top == 48)
    }
}
