import AppKit
import PDFKit
import Synchronization
import Testing

@testable import PurserKit

/// The largest register: it is read, printed and exported while its window stays alive, and Cancel
/// stops it.
@MainActor @Suite(.serialized) struct LargeReportTests {
    nonisolated private static let rows = 50_000
    private static let household = Task.detached { SyntheticBackend(rows: rows) }
    private let home: PrintHarness

    init() async throws {
        home = try await PrintHarness(backend: await Self.household.value)
        try await home.open(
            .account(try home.account("Everyday Checking"), transaction: nil), as: AccountPage.self)
        await home.wait("the page is quiet") {
            (home.window.page as? AccountPage)?.table.rows.loaded.isEmpty == false
        }
    }

    /// The longest that the main thread was busy with one thing while `body` ran.
    private func longestStall(_ body: () async throws -> Void) async rethrows -> Duration {
        var longest = Duration.zero
        let watch = Task { @MainActor in
            let clock = ContinuousClock()
            var last = clock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
                longest = max(longest, clock.now - last)
                last = clock.now
            }
        }
        try await body()
        watch.cancel()
        return longest
    }

    /// A person sees a window that does not answer for a quarter of a second.
    private static let most = Duration.milliseconds(250)

    @Test func itPrintsWhileTheWindowAnswers() async throws {
        var pdf: PDFDocument?
        let stall = try await longestStall { pdf = try await home.print() }
        #expect(stall < Self.most, "\(stall)")
        let read = try #require(pdf)
        #expect(read.pageCount > 1_000)
        #expect(read.words(read.pageCount - 1).contains("Page \(read.pageCount) of "))
        #expect(read.words(read.pageCount - 1).contains("Payee"))
    }

    @Test func itExportsWhileTheWindowAnswers() async throws {
        let total = try #require((home.window.page as? AccountPage)?.model?.total)
        let stall = await longestStall {
            home.window.perform(.exportFile)
            await home.wait("it is written") { !home.window.reports.isBusy }
        }
        #expect(stall < Self.most, "\(stall)")
        let file = home.file(try #require(home.offered.first), "csv")
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.utf8.count { $0 == UInt8(ascii: "\n") } == total + 1)
    }

    /// The line at the window's foot counts, and its button stops the work: nothing is printed and
    /// no file is there.
    @Test func cancelStopsIt() async throws {
        let line = home.window.reports.line
        for command in [CommandID.exportFile, .printPage] {
            var isPrinting = false
            home.window.reports.prepare = { _ in isPrinting = true }
            home.window.perform(command)
            await home.wait("it says how far it is") {
                !line.isHidden && line.text.hasPrefix("Reading ")
                    && line.text.contains(" of ") && line.text.hasSuffix(" transactions…")
            }
            #expect(!home.window.canPerform(command))
            let row = try #require(line.subviews.lazy.compactMap { $0 as? NSStackView }.first)
            let button = try #require(row.views.lazy.compactMap { $0 as? NSButton }.first)
            #expect(button.title == "Cancel")
            button.performClick(nil)
            await home.wait("it stopped") { !home.window.reports.isBusy }
            #expect(line.isHidden && !isPrinting && home.files.isEmpty)
            #expect(home.window.window?.attachedSheet == nil, "a cancelled read is no failure")
            #expect(home.window.canPerform(command))
        }
    }

    @Test func aClosedWindowStopsIt() async throws {
        home.window.perform(.exportFile)
        await home.wait("it reads") { home.window.reports.line.text.contains(" of ") }
        home.window.windowWillClose(
            Notification(name: NSWindow.willCloseNotification, object: home.window.window))
        await home.wait("it stopped") { !home.window.reports.isBusy }
        #expect(home.files.isEmpty)
    }
}

/// What goes wrong while a report is read.
@MainActor @Suite struct FailedReportTests {
    @Test func aFailedReadWritesNoFileAndSaysWhy() async throws {
        let backend = SyntheticBackend(rows: 700)
        let home = try await PrintHarness(backend: backend)
        try await home.open(
            .account(try home.account("Everyday Checking"), transaction: nil), as: AccountPage.self)
        backend.answer("/transactions/selection/totals") { _ in
            APIAnswer(status: 500, body: Data(#"{"detail":"The server is resting."}"#.utf8))
        }
        for command in [CommandID.exportFile, .printPage] {
            home.window.perform(command)
            await home.wait("it says so") { home.window.window?.attachedSheet != nil }
            #expect(home.files.isEmpty && !home.window.reports.isBusy)
            let window = try #require(home.window.window)
            window.endSheet(try #require(window.attachedSheet))
        }
    }

    /// The page lost the chosen table while the save panel was open.
    @Test func aTableThatWentAwayIsSaid() async throws {
        let home = try await PrintHarness()
        let window = try #require(home.window.window)
        let offer = ReportOffer("Lots", tables: ["Lots", "Closed Lots"]) { _ in
            Report(title: "Lots", details: [], tables: [ReportTable(columns: [], lines: [])])
        }
        home.window.reports.export(offer, session: home.session, in: window)
        await home.wait("it says so") { window.attachedSheet != nil }
        #expect(home.files.isEmpty)
        window.endSheet(try #require(window.attachedSheet))
    }

    /// Figures as the server sent them, and no text that a spreadsheet would run.
    @Test func aCSVIsQuotedAndSafe() throws {
        let table = ReportTable(
            columns: [
                ReportColumn(id: "payee", title: "Payee"),
                ReportColumn(id: "amount", title: "Amount", kind: .figure),
            ],
            lines: [
                ReportLine(
                    cells: [
                        ReportCell(text: "Fourth, \"Coffee\"", memo: "two\nlines"),
                        ReportCell(text: "-$1.50", copied: "-1.5000"),
                    ], currency: "USD"),
                ReportLine(
                    cells: [ReportCell(text: "=SUM(A1)"), ReportCell(text: "€2.00", copied: "2")],
                    currency: "EUR"),
                ReportLine(cells: [ReportCell(), ReportCell(text: "part")], isPart: true),
            ], memoColumn: 0)
        let text = try ReportFile.csv(table, showsMemos: true)
        #expect(text.hasPrefix("\u{FEFF}"))
        #expect(
            PrintHarness.rows(text) == [
                ["Payee", "Memo", "Amount", "Currency"],
                ["Fourth, \"Coffee\"", "two\nlines", "-1.5000", "USD"],
                ["'=SUM(A1)", "", "2", "EUR"],
            ])
        #expect(PrintHarness.rows(try ReportFile.csv(table, showsMemos: false))[1].count == 3)
        #expect(ReportFile.name("A/B: C") == "A-B- C")
    }
}
