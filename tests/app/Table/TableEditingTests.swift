import AppKit
import Testing

@MainActor @Suite struct TableEditingTests {
    /// The fields a page would supply, and what was saved.
    @MainActor final class Fields {
        let payee = NSTextField(string: "")
        let amount = NSTextField(string: "")
        let memo = NSTextField(string: "")
        var saves: [String] = []
        var refusal: String?
        /// Holds a save until the test lets it end.
        var hold: CheckedContinuation<Void, Never>?
        var holds = false

        struct Refused: LocalizedError { let errorDescription: String? }

        func editors(_ row: Entry) -> RowEditors {
            payee.stringValue = row.payee
            amount.stringValue = row.amount
            return RowEditors(cells: ["payee": payee, "amount": amount], secondLine: memo) {
                self.saves.append(self.payee.stringValue)
                if self.holds { await withCheckedContinuation { self.hold = $0 } }
                if let refusal = self.refusal { throw Refused(errorDescription: refusal) }
            }
        }
    }

    private let fields = Fields()

    private func bench(outline: Bool = false) -> Bench {
        let bench = Bench(outline: outline) { [fields] in $0.editors = fields.editors }
        bench.table.setRows(Entry.many(0..<20))
        bench.settle()
        bench.table.select("t2", scroll: false)
        return bench
    }

    private func editing(_ bench: Bench) -> NSView? {
        (bench.window.firstResponder as? NSTextView)?.delegate as? NSView
    }

    private func until(_ done: () -> Bool) async throws {
        #expect(await happens(done))
    }

    @Test(arguments: [false, true]) func returnTurnsTheRowIntoFields(outline: Bool) {
        let bench = bench(outline: outline)
        bench.pressReturn()
        #expect(bench.table.isEditing)
        #expect(fields.payee.superview === bench.cell(2, "payee"))
        #expect(fields.payee.stringValue == "Payee 2")
        #expect(editing(bench) === fields.payee)
        #expect(bench.view.rect(ofRow: 2).height > bench.view.rect(ofRow: 3).height)
        #expect(fields.memo.isDescendant(of: bench.view))
    }

    /// Copy, Void and Duplicate take the row from `selection`: it is the one its line shows, also when
    /// that came while the fields were open.
    @Test(arguments: [false, true]) func theSelectionIsTheRowThatCameDuringTheEdit(outline: Bool) {
        let bench = bench(outline: outline)
        #expect(bench.table.selection.map(\.amount) == ["-2.50"])
        for amount in ["-55.00", "-60.00"] {
            bench.pressReturn()
            #expect(bench.table.isEditing)
            var now = Entry.many(0..<20)
            now[2].amount = amount
            bench.table.setPage(now, at: 0, total: 20)
            // As the commands of the toolbar do all the time.
            _ = bench.table.selection
            bench.pressEscape()
            #expect(!bench.table.isEditing && bench.text(2, "amount") == amount)
            #expect(bench.table.selection.map(\.amount) == [amount])
            #expect(bench.table.copiedText?.contains(amount) == true)
        }
    }

    /// macOS passes Space on from a button in a table, and the table beeped at it.
    @Test(arguments: [false, true]) func spacePressesAButtonInTheRow(outline: Bool) {
        @MainActor final class Counter: NSObject {
            var presses = 0
            @objc func press() { presses += 1 }
        }
        /// Takes the keyboard also on a Mac without Keyboard Navigation.
        final class Button: NSButton { override var acceptsFirstResponder: Bool { true } }
        let counter = Counter()
        let button = Button(title: "Add Line", target: counter, action: #selector(Counter.press))
        let payee = NSTextField(string: "")
        let bench = Bench(outline: outline) {
            $0.editors = { _ in RowEditors(cells: ["payee": payee], secondLine: button) {} }
        }
        bench.table.setRows(Entry.many(0..<20))
        bench.settle()
        bench.table.select("t2", scroll: false)
        bench.pressReturn()
        #expect(bench.table.isEditing && button.window === bench.window)
        #expect(bench.window.makeFirstResponder(button))
        bench.press(" ", code: 49)
        #expect(counter.presses == 1)
        #expect(bench.window.firstResponder === button)
    }

    /// The first click on a field that is always in its row types there, as in an import's tables.
    @Test(arguments: [false, true]) func aFieldInARowTakesItsClick(outline: Bool) throws {
        let bench = bench(outline: outline)
        let click = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: bench.window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1))
        let field = NSComboBox()
        bench.cell(5, "payee")?.addSubview(field)
        #expect(bench.view.validateProposedFirstResponder(field, for: click))
        field.isEnabled = false
        #expect(!bench.view.validateProposedFirstResponder(field, for: click))
    }

    /// It belongs to the first edited cell and reaches past it, where other cells are on top.
    @Test func aClickOnTheSecondLineReachesItsField() throws {
        let bench = bench()
        bench.pressReturn()
        bench.settle()
        #expect(fields.memo.isDescendant(of: try #require(bench.cell(2, "payee"))))
        let superview = try #require(bench.view.superview)
        for x in [4, fields.memo.bounds.maxX - 4] {
            let point = NSPoint(x: x, y: fields.memo.bounds.midY)
            #expect(bench.view.hitTest(superview.convert(point, from: fields.memo)) === fields.memo)
        }
        #expect(fields.memo.bounds.width > bench.view.tableColumns[1].width)
    }

    @Test func tabGoesRoundTheFields() {
        let bench = bench()
        bench.pressReturn()
        bench.pressTab()
        #expect(editing(bench) === fields.amount)
        bench.pressTab()
        #expect(editing(bench) === fields.memo)
        bench.pressTab()
        #expect(editing(bench) === fields.payee)
    }

    @Test func returnSavesOnceAndGivesTheKeyboardBack() async throws {
        let bench = bench()
        fields.holds = true
        bench.pressReturn()
        fields.payee.stringValue = "Harbor Market"
        bench.pressReturn()
        bench.pressReturn()
        try await until { fields.hold != nil }
        #expect(fields.saves == ["Harbor Market"])
        bench.pressEscape()
        #expect(bench.table.isEditing)
        fields.hold?.resume()
        try await until { !bench.table.isEditing }
        #expect(bench.window.firstResponder === bench.view)
        #expect(bench.selected == ["t2"])
        #expect(fields.payee.superview == nil)
        #expect(bench.view.rect(ofRow: 2).height == bench.view.rect(ofRow: 3).height)
    }

    /// The first press saved before the second one came.
    @Test func aDoubleReturnDoesNotOpenTheRowAgain() async throws {
        let bench = bench()
        bench.pressReturn()
        bench.pressReturn()
        try await until { !bench.table.isEditing }
        bench.pressReturn()
        #expect(!bench.table.isEditing && fields.saves.count == 1)
        try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
        bench.pressReturn()
        #expect(bench.table.isEditing)
    }

    @Test func escapePutsTheRowBack() {
        let bench = bench()
        bench.pressReturn()
        fields.payee.stringValue = "Something else"
        bench.pressEscape()
        #expect(!bench.table.isEditing)
        #expect(fields.saves.isEmpty)
        #expect(bench.text(2, "payee") == "Payee 2")
        #expect(bench.window.firstResponder === bench.view)
    }

    @Test func aRefusedSaveKeepsTheFieldsAndSaysWhy() async throws {
        let bench = bench()
        fields.refusal = "The date is in a closed period."
        bench.pressReturn()
        fields.payee.stringValue = "Kept"
        bench.pressReturn()
        try await until { bench.table.session?.problem.isHidden == false }
        #expect(bench.table.session?.problem.stringValue == "The date is in a closed period.")
        #expect(fields.payee.stringValue == "Kept")
        #expect(fields.payee.superview === bench.cell(2, "payee"))
        #expect(editing(bench) === fields.payee)
        fields.refusal = nil
        bench.table.saveEdit()
        try await until { !bench.table.isEditing }
        #expect(fields.saves.count == 2)
    }

    @Test(arguments: [false, true])
    func anUpdateNeverReplacesTheRowBeingEdited(outline: Bool) {
        let bench = bench(outline: outline)
        bench.pressReturn()
        fields.payee.stringValue = "Half typed"
        var rows = Entry.many(0..<20)
        rows[2].payee = "From the server"
        rows[3].payee = "Also new"
        bench.table.setRows(rows)
        #expect(bench.text(3, "payee") == "Also new")
        #expect(fields.payee.stringValue == "Half typed")
        #expect(editing(bench) === fields.payee)
        // Rows that come or go wait, because the fields would go with their row.
        bench.table.setRows([Entry(id: "new", payee: "New")] + rows)
        #expect(fields.payee.superview === bench.cell(2, "payee"))
        #expect(bench.view.numberOfRows == 20)
        // What is selected and copied is what is on screen, not what waits.
        bench.table.select("t7", scroll: false)
        #expect(bench.selected == ["t7"])
        #expect(bench.table.row(atTableRow: 7)?.id == "t7")
        bench.table.select("t2", scroll: false)
        bench.pressEscape()
        #expect(bench.view.numberOfRows == 21)
        #expect(bench.text(3, "payee") == "From the server")
        #expect(bench.selected == ["t2"])
    }

    @Test func theEditedRowCanBeGoneWhenTheEditEnds() {
        let bench = bench()
        bench.pressReturn()
        bench.table.setRows(Entry.many(5..<20))
        #expect(bench.table.isEditing)
        bench.pressEscape()
        #expect(!bench.table.isEditing)
        #expect(bench.view.numberOfRows == 15)
        #expect(bench.selected.isEmpty)
        #expect(bench.window.firstResponder === bench.view)
    }

    @Test func aSecondRowDoesNotOpenBesideTheFirst() {
        let bench = bench()
        bench.pressReturn()
        bench.table.beginEditing("t5")
        #expect(bench.table.session?.path == ["t2"])
        bench.table.sort(by: "payee")
        #expect(bench.table.sort == nil)
    }

    @Test func returnOpensARowWithoutFieldsAndSpacePreviewsIt() {
        var opened: [String] = []
        var previewed: [String] = []
        let bench = Bench {
            $0.onOpen = { opened.append($0.id) }
            $0.onPreview = { previewed.append($0.id) }
        }
        bench.table.setRows(Entry.many(0..<5))
        bench.table.select("t1", scroll: false)
        bench.pressReturn()
        bench.press(" ", code: 49)
        #expect(opened == ["t1"])
        #expect(previewed == ["t1"])
    }

    /// A sheet with a list in it: Return is the sheet's default button until a row is selected.
    @Test func returnIsTheDefaultButtonsWhileNothingIsSelected() {
        final class Presses: NSObject {
            var count = 0
            @objc func press() { count += 1 }
        }
        var opened: [String] = []
        let bench = Bench { $0.onOpen = { opened.append($0.id) } }
        let presses = Presses()
        let button = NSButton(
            title: "Save", target: presses, action: #selector(Presses.press))
        button.keyEquivalent = "\r"
        bench.table.view.addSubview(button)
        bench.table.setRows(Entry.many(0..<3))
        bench.pressReturn()
        #expect(presses.count == 1 && opened.isEmpty)
        bench.table.select("t1", scroll: false)
        bench.pressReturn()
        #expect(presses.count == 1 && opened == ["t1"])
    }

    // MARK: A new row

    private let draft = Entry(id: "draft", payee: "")

    @Test(arguments: [false, true]) func aNewRowOpensAboveTheOthers(outline: Bool) {
        let bench = bench(outline: outline)
        bench.table.beginDraft(draft, at: "amount")
        #expect(bench.view.numberOfRows == 21)
        #expect(fields.payee.superview === bench.cell(0, "payee"))
        #expect(editing(bench) === fields.amount)
        #expect(bench.text(3, "payee") == "Payee 2")
        #expect(bench.table.rowCount == 20)
        #expect(bench.selected == ["t2"])
        bench.pressEscape()
        #expect(bench.view.numberOfRows == 20)
        #expect(bench.table.rows.draft == nil)
        #expect(bench.selected == ["t2"])
        #expect(bench.window.firstResponder === bench.view)
    }

    @Test(arguments: [false, true]) func aSavedNewRowGivesWayToTheOneItBecame(outline: Bool)
        async throws
    {
        let bench = bench(outline: outline)
        bench.table.beginDraft(draft, at: "payee")
        fields.payee.stringValue = "Harbor Market"
        // The read that brings the new row may come before the save has ended.
        fields.holds = true
        bench.pressReturn()
        try await until { fields.hold != nil }
        bench.table.setRows([Entry(id: "new", payee: "Harbor Market")] + Entry.many(0..<20))
        #expect(fields.payee.superview === bench.cell(0, "payee"))
        fields.hold?.resume()
        try await until { !bench.table.isEditing }
        #expect(bench.view.numberOfRows == 21)
        #expect(bench.text(0, "payee") == "Harbor Market")
        #expect(bench.text(1, "payee") == "Payee 0")
    }

    @Test(arguments: [false, true]) func aRefusedNewRowStaysOpenWithItsWords(outline: Bool)
        async throws
    {
        let bench = bench(outline: outline)
        fields.refusal = "Choose a category."
        bench.table.beginDraft(draft, at: "payee")
        fields.payee.stringValue = "Kept"
        bench.pressReturn()
        try await until { bench.table.session?.problem.isHidden == false }
        #expect(fields.payee.stringValue == "Kept")
        #expect(bench.table.rows.draft?.id == "draft")
    }

    /// The list is read in pages, and goes on being read below the row.
    @Test func aListReadInPagesHasANewRowToo() {
        let bench = Bench { [fields] in $0.editors = fields.editors }
        bench.table.setPage(Entry.many(0..<200), at: 0, total: 1_000)
        bench.settle()
        bench.table.beginDraft(draft, at: "payee")
        #expect(bench.view.numberOfRows == 1_001)
        bench.table.setPage(Entry.many(200..<400), at: 200, total: 1_000)
        #expect(bench.table.row(atTableRow: 201)?.id == "t200")
        #expect(fields.payee.superview === bench.cell(0, "payee"))
        bench.pressEscape()
        #expect(bench.view.numberOfRows == 1_000)
        #expect(bench.table.row(atTableRow: 200)?.id == "t200")
    }

    @Test func aNewRowWaitsForTheOneBeingEdited() {
        let bench = bench()
        bench.pressReturn()
        bench.table.beginDraft(draft, at: "payee")
        #expect(bench.table.session?.path == ["t2"])
        #expect(bench.view.numberOfRows == 20)
    }

    // MARK: Lines under the columns

    @MainActor final class Lines: NSView, ColumnAligned {
        var columns: [String: ClosedRange<CGFloat>] = [:]
        var tall: CGFloat = 60
        let first = NSTextField(string: "")
        let second = NSTextField(string: "")

        init() {
            super.init(frame: .zero)
            addSubview(first)
            addSubview(second)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not from a nib") }

        override var fittingSize: NSSize { NSSize(width: 100, height: tall) }

        func align(to columns: [String: ClosedRange<CGFloat>]) { self.columns = columns }
    }

    @Test func aTallerSecondLineStandsUnderTheColumnsAndTakesPartInTab() throws {
        let lines = Lines()
        let bench = Bench { [fields] in
            $0.editors = { row in
                var editors = fields.editors(row)
                editors.secondLine = lines
                return editors
            }
        }
        bench.table.setRows(Entry.many(0..<5))
        bench.settle()
        bench.table.select("t2", scroll: false)
        bench.pressReturn()
        bench.settle()
        #expect(bench.view.rect(ofRow: 2).height == bench.view.rect(ofRow: 3).height + 66)
        let amount = try #require(lines.columns["amount"])
        let column = bench.view.rect(ofColumn: bench.view.column(withIdentifier: .init("amount")))
        let shown = lines.convert(NSPoint(x: amount.lowerBound, y: 0), to: bench.view)
        #expect(abs(shown.x - column.minX) < 1)
        #expect(lines.columns["note"] == nil)
        for expected in [fields.amount, lines.first, lines.second, fields.payee] {
            bench.pressTab()
            #expect(editing(bench) === expected)
        }
        lines.tall = 90
        bench.table.editorResized()
        #expect(bench.view.rect(ofRow: 2).height == bench.view.rect(ofRow: 3).height + 96)
    }
}
