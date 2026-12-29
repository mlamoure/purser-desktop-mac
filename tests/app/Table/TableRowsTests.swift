import Testing

@Suite struct TableRowsTests {
    private func rows(total: Int, _ pages: Range<Int>...) -> TableRows<Entry> {
        var rows = TableRows<Entry>()
        for page in pages {
            _ = rows.setPage(Entry.many(page), at: page.lowerBound, total: total)
        }
        return rows
    }

    private func wanted(
        _ rows: TableRows<Entry>, _ visible: Range<Int>, asked: [Range<Int>] = [], limit: Int = 2
    ) -> [Range<Int>] { rows.wanted(visible, page: 200, asked: asked, limit: limit) }

    @Test func theFirstPageMakesTheListAsLongAsItsTotal() {
        let rows = rows(total: 50_000, 0..<200)
        #expect(rows.count == 50_000)
        #expect(rows[199]?.id == "t199")
        #expect(rows[200] == nil)
        #expect(!rows.isComplete)
    }

    @Test func aLargeListReadsOnlyThePagesInViewAndTheirNeighbours() {
        let rows = rows(total: 50_000, 0..<200)
        #expect(wanted(rows, 0..<30) == [200..<400])
        #expect(wanted(rows, 30_010..<30_040) == [30_000..<30_200, 30_200..<30_400])
        #expect(wanted(rows, 30_010..<30_040, limit: 3).last == 29_800..<30_000)
        #expect(wanted(rows, 49_990..<50_000) == [49_800..<50_000, 49_600..<49_800])
        #expect(wanted(rows, 30_010..<30_040, limit: 0).isEmpty)
    }

    @Test func whatIsAskedForIsNotAskedForAgain() {
        let rows = rows(total: 50_000, 0..<200)
        #expect(wanted(rows, 1_000..<1_030, asked: [1_000..<1_200], limit: 1) == [1_200..<1_400])
    }

    @Test func aShortFirstReadIsFilledUp() {
        #expect(wanted(rows(total: 1_000, 0..<50), 0..<30) == [50..<200, 200..<400])
        #expect(wanted(rows(total: 60, 0..<50), 0..<30) == [50..<60])
        #expect(wanted(rows(total: 50, 0..<50), 0..<30).isEmpty)
    }

    @Test func aPageOfTheSameLengthChangesOnlyItsOwnRows() {
        var rows = rows(total: 600, 0..<200, 200..<400)
        #expect(rows.setPage(Entry.many(200..<400), at: 200, total: 600) == .values(200..<400))
        #expect(rows.index(of: "t399") == 399)
        #expect(wanted(rows, 0..<30).isEmpty)
    }

    @Test func aRowAddedAboveLeavesTheOthersOnScreenAndReadsThemAgain() {
        var rows = rows(total: 400, 0..<200, 200..<400)
        let new = [Entry(id: "new", payee: "New")] + Entry.many(0..<199)
        #expect(rows.setPage(new, at: 0, total: 401) == .structure)
        #expect(rows.count == 401)
        #expect(rows.index(of: "new") == 0)
        #expect(rows[250]?.id == "t250")
        #expect(rows[400] == nil)
        #expect(wanted(rows, 200..<230) == [200..<400, 400..<401])
        #expect(rows.setPage(Entry.many(199..<399), at: 200, total: 401) == .structure)
        #expect(rows.index(of: "t199") == 200)
    }

    @Test func aRowThatMovedToAnotherPageIsInOnePlace() {
        var rows = rows(total: 400, 0..<200, 200..<400)
        let new = [Entry.many(300..<301)[0]] + Entry.many(0..<199)
        #expect(rows.setPage(new, at: 0, total: 400) == .structure)
        #expect(rows.index(of: "t300") == 0)
        #expect(rows[300] == nil)
        #expect(rows.loaded.filter { $0.id == "t300" }.count == 1)
    }

    @Test func aShorterListLosesItsEnd() {
        var rows = rows(total: 400, 0..<200, 200..<400)
        #expect(rows.setPage(Entry.many(0..<150), at: 0, total: 150) == .structure)
        #expect(rows.count == 150)
        #expect(rows.index(of: "t160") == nil)
        #expect(rows.isComplete)
    }

    /// A page changes only the entries of its own rows, so that a change to one row of a long list
    /// costs a page and not the list. Whatever arrives in whatever order, each row that is here is
    /// found in its place and is in one place only.
    @Test func everyRowIsFoundWhereItIsWhateverArrives() {
        var server = Entry.many(0..<900)
        var rows = TableRows<Entry>()
        var next = 1
        // The same changes in every run.
        func pick(_ count: Int) -> Int {
            next = (next * 48_271) % 2_147_483_647
            return next % count
        }
        for step in 0..<600 {
            switch pick(4) {
            case 0: server.insert(Entry(id: "new\(step)", payee: ""), at: pick(server.count))
            case 1: server.remove(at: pick(server.count))
            case 2: server.insert(server.remove(at: pick(server.count)), at: pick(server.count))
            default: break
            }
            let from = pick(server.count) / 100 * 100
            let page = Array(server[from..<min(from + 100, server.count)])
            _ = rows.setPage(page, at: from, total: server.count)
            #expect(page.indices.allSatisfy { rows[from + $0]?.id == page[$0].id })
            #expect(rows.count == server.count)
            #expect(rows.loadedCount == rows.loaded.count)
            #expect(
                rows.lines.allSatisfy { line in
                    rows[line].map { rows.index(of: $0.id) == line } ?? true
                })
        }
    }

    @Test func anotherOrderKeepsTheLengthAndNoRow() {
        var rows = rows(total: 400, 0..<200)
        rows.forget()
        #expect(rows.count == 400)
        #expect(rows.loaded.isEmpty)
        #expect(rows.index(of: "t0") == nil)
    }

    @Test func aTotalBelowWhatArrivedIsNotBelieved() {
        var rows = TableRows<Entry>()
        _ = rows.setPage(Entry.many(0..<10), at: 0, total: 8)
        #expect(rows.count == 10)
    }

    /// Pages stay where the server has them while a new row is typed above them.
    @Test func aDraftStandsAboveTheListAndIsNoPartOfIt() {
        var rows = rows(total: 1_000, 0..<200)
        rows.draft = Entry(id: "draft", payee: "")
        #expect(rows.count == 1_001)
        #expect(rows.listed == 1_000)
        #expect(rows[0]?.id == "draft")
        #expect(rows[1]?.id == "t0")
        #expect(rows.index(of: "draft") == 0)
        #expect(rows.index(of: "t5") == 6)
        #expect(!rows.loaded.contains { $0.id == "draft" })
        #expect(rows.lines == 1..<1_001)
        #expect(wanted(rows, 195..<205, limit: 1) == [200..<400])
        #expect(
            rows.setPage(Entry.many(200..<400), at: 200, total: 1_000) == .values(201..<401))
        #expect(rows[201]?.id == "t200")
        rows.draft = nil
        #expect(rows.index(of: "t200") == 200)
    }
}
