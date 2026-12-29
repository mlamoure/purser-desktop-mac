import AppKit
import PDFKit
import Testing

@testable import PurserKit

/// An account's register on paper and in a file.
@MainActor @Suite(.serialized) struct RegisterPrintTests {
    private static let household = Task.detached { SyntheticBackend(rows: 700) }
    private let home: PrintHarness

    init() async throws { home = try await PrintHarness(backend: await Self.household.value) }

    private func everyday() async throws -> AccountPage {
        try await home.open(
            .account(try home.account("Everyday Checking"), transaction: nil), as: AccountPage.self)
    }

    /// The server's own answers for the page's list, read another way.
    private func served(_ page: AccountPage) async throws -> WholeRegister {
        let model = try #require(page.model)
        return try await WholeRegister.read(
            client: try #require(home.session.client),
            query: model.filters.query(account: page.id, today: home.session.today),
            order: model.order)
    }

    @Test func everyRowIsOnPaperUnderRepeatedHeadings() async throws {
        let page = try await everyday()
        let whole = try await served(page)
        #expect(page.table.rows.loaded.count < whole.rows.count, "the screen has only a part")
        let pdf = try await home.print()
        #expect(pdf.pageCount > 10)
        let words = (0..<pdf.pageCount).map { pdf.words($0) }
        #expect(words[0].hasPrefix("Everyday Checking"))
        for (number, page) in words.enumerated() {
            #expect(page.contains("Payee") && page.contains("Amount") && page.contains("Balance"))
            #expect(page.contains("Everyday Checking"), "whose rows they are")
            #expect(page.contains("Page \(number + 1) of \(pdf.pageCount)"))
            #expect(page.contains("Printed "))
        }
        let values = home.session.values
        let context = try #require(page.model?.context)
        let first = RegisterRowWords(try #require(whole.rows.first), in: context)
        let last = RegisterRowWords(try #require(whole.rows.last), in: context)
        let balances = (try #require(first.balance), try #require(last.balance))
        #expect(words[0].contains(first.name) && words[0].contains(balances.0))
        #expect(words.last?.contains(balances.1) == true)
        // The total is the server's.
        #expect(words.last?.contains(RegisterReport.words(whole.totals, values)) == true)
        // Each row once: the dates of the rows that are printed are as many as the rows.
        let dates = words.joined().ranges(of: /[A-Z][a-z]{2} \d{1,2}, \d{4}/).count
        #expect(dates >= whole.rows.count)
    }

    @Test func theFileHasTheServersFiguresUnchanged() async throws {
        let page = try await everyday()
        let whole = try await served(page)
        page.showsMemos = false
        let rows = try await home.export()
        #expect(home.offered == ["Everyday Checking All Activity"])
        #expect(
            rows[0] == [
                "Cleared", "Date", "Payee", "Category", "Amount", "Voided", "Balance", "Currency",
            ])
        #expect(rows.count == whole.rows.count + 1)
        for (row, source) in zip(rows.dropFirst(), whole.rows) {
            #expect(row[1] == source.date.iso)
            let isVoided = source.void != nil || source.status == "void"
            #expect(row[4] == (isVoided ? "" : source.amount?.string ?? ""))
            #expect(row[5] == (isVoided ? "yes" : "") && row[7] == "USD")
            #expect(row[6] == source.balance?.string ?? "")
        }
    }

    @Test func memosAreAColumnOfTheirOwnWhereTheyShow() async throws {
        let page = try await everyday()
        page.showsMemos = true
        defer { page.showsMemos = false }
        let rows = try await home.export()
        #expect(rows[0][2...3] == ["Payee", "Memo"])
        #expect(rows.dropFirst().contains { !$0[3].isEmpty })
        #expect(rows.allSatisfy { $0.count == rows[0].count })
        let with = try await home.print()
        home.choices = { $0.memos.performClick(nil) }
        let without = try await home.print()
        #expect(without.pageCount < with.pageCount)
    }

    @Test func aHiddenColumnIsNotPrinted() async throws {
        let page = try await everyday()
        page.table.table.tableColumn(withIdentifier: .init("category"))?.isHidden = true
        let rows = try await home.export()
        #expect(!rows[0].contains("Category"))
        let pdf = try await home.print()
        #expect(!pdf.words(0).contains("Category"))
    }

    @Test func onlyTheSelectedRowsArePrintedWhenAsked() async throws {
        let page = try await everyday()
        page.table.table.selectRowIndexes([1, 3], byExtendingSelection: false)
        let ids = Set(page.selectedRows.map(\.row.id))
        #expect(ids.count == 2)
        home.choices = { accessory in
            #expect(accessory.selected.isEnabled && accessory.all.state == .on)
            accessory.selected.performClick(nil)
            #expect(accessory.localizedSummaryItems().first?[.itemDescription] == "Selected Rows")
        }
        let pdf = try await home.print()
        #expect(pdf.pageCount == 1)
        let client = try #require(home.session.client)
        let totals = try await client.get(
            SelectionTotals.request(.rows(ids), query: []), as: SelectionTotals.self)
        #expect(totals.count == 2)
        #expect(pdf.words(0).contains(RegisterReport.words(totals, home.session.values)))
        // The file is the whole view, whatever is selected.
        let rows = try await home.export()
        #expect(rows.count > 100)
    }

    @Test func withoutASelectionThereIsNoSuchChoice() async throws {
        let page = try await everyday()
        page.table.table.deselectAll(nil)
        home.choices = { #expect(!$0.selected.isEnabled) }
        _ = try await home.print()
        #expect(home.isAccessoryThere)
    }

    /// Letter and A4, both ways and at another scale: the paper asked for, and more rows on it when
    /// they are smaller.
    @Test func thePaperIsTheOneThatIsSetUp() async throws {
        _ = try await everyday()
        let letter = try await home.print(.letter)
        let a4 = try await home.print(.a4)
        let wide = try await home.print(.letter, landscape: true)
        let small = try await home.print(.letter, scale: 0.5)
        func size(_ pdf: PDFDocument) -> CGSize? { pdf.page(at: 0)?.bounds(for: .mediaBox).size }
        #expect(size(letter) == CGSize(width: 612, height: 792))
        let metric = try #require(size(a4))
        #expect(metric.width.rounded() == 595 && metric.height.rounded() == 842)
        #expect(size(wide) == CGSize(width: 792, height: 612))
        #expect(wide.pageCount > letter.pageCount)
        // Half the size is twice the rows on a page, not four times: it is scaled once.
        let part = Double(letter.pageCount) / Double(small.pageCount)
        #expect(part > 1.7 && part < 2.6, "\(letter.pageCount) and \(small.pageCount) pages")
    }

    @Test func thePageSetupIsTheWindowsOwn() async throws {
        _ = try await everyday()
        #expect(home.window.canPerform(.pageSetup))
        #expect(home.window.reports.printInfo !== NSPrintInfo.shared)
        _ = try await home.print(.a4, landscape: true)
        #expect(home.window.reports.printInfo.orientation == .landscape)
        #expect(home.window.reports.printInfo.jobDisposition == .spool, "a print is of its own")
    }

    /// Nobody can read it from a dark window's colours on white paper.
    @Test func aDarkWindowPrintsAsALightOne() async throws {
        _ = try await everyday()
        func image() async throws -> Data? {
            let page = try #require(try await home.print().page(at: 1))
            return page.thumbnail(of: NSSize(width: 612, height: 792), for: .mediaBox)
                .tiffRepresentation
        }
        home.window.window?.appearance = NSAppearance(named: .aqua)
        let light = try await image()
        home.window.window?.appearance = NSAppearance(named: .darkAqua)
        let dark = try await image()
        #expect(light != nil && dark == light)
    }

    @Test func aCancelledPanelWritesNothing() async throws {
        _ = try await everyday()
        home.cancelsPanel = true
        home.window.perform(.exportFile)
        await home.wait("it is over") { !home.window.reports.isBusy }
        #expect(home.files.isEmpty)
        #expect(home.window.window?.attachedSheet == nil)
    }
}
