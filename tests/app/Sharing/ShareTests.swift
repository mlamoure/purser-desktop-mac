import AppKit
import Testing

@testable import PurserKit

/// Share…: the file, the menus, and that nothing is left behind.
@MainActor @Suite(.serialized) struct ShareTests {
    private func open() async throws -> (PrintHarness, AccountPage) {
        let home = try await PrintHarness()
        let page = try await home.open(
            .account(try home.account("Everyday Checking"), transaction: nil),
            as: AccountPage.self)
        return (home, page)
    }

    private var left: [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: SharedFile.folder.path)) ?? []
    }

    @Test func theFileIsThereForTheServiceAndGoneAfterwards() async throws {
        SharedFile.removeAll()
        let (home, page) = try await open()
        page.table.table.selectRowIndexes([1, 2], byExtendingSelection: false)
        for ending in 0..<3 {
            var file: URL?
            home.window.reports.showChoices = { url, _ in file = url }
            home.window.perform(.share)
            await home.wait("it is written") { file != nil && !home.window.reports.isBusy }
            let url = try #require(file)
            #expect(url.lastPathComponent == "Everyday Checking.csv")
            #expect(PrintHarness.rows(try String(contentsOf: url, encoding: .utf8)).count == 3)
            #expect(left.count == 1)
            let picker = SharePicker(url)
            let system = NSSharingServicePicker(items: [url])
            let service = NSSharingService(
                title: "Example", image: NSImage(), alternateImage: nil, handler: {})
            switch ending {
            case 0: picker.sharingServicePicker(system, didChoose: nil)
            case 1:
                picker.sharingServicePicker(system, didChoose: service)
                #expect(left.count == 1, "the service still reads it")
                picker.sharingService(service, didShareItems: [url])
            default:
                picker.sharingServicePicker(system, didChoose: service)
                picker.sharingService(
                    service, didFailToShareItems: [url], error: CocoaError(.userCancelled))
            }
            #expect(left.isEmpty)
        }
    }

    @Test func quittingLeavesNothing() throws {
        let file = try SharedFile.place("Rows.csv")
        try Data("a".utf8).write(to: file)
        #expect(!left.isEmpty)
        SharedFile.removeAll()
        #expect(left.isEmpty)
    }

    @Test func aFailedReadLeavesNoFile() async throws {
        SharedFile.removeAll()
        let backend = SyntheticBackend(rows: 700)
        let home = try await PrintHarness(backend: backend)
        let page = try await home.open(
            .account(try home.account("Everyday Checking"), transaction: nil),
            as: AccountPage.self)
        await home.wait("the first rows") { page.table.rows[0] != nil }
        page.table.table.selectAll(nil)
        backend.answer("/transactions/selection/totals") { _ in
            APIAnswer(status: 500, body: Data(#"{"detail":"The server is resting."}"#.utf8))
        }
        home.window.reports.showChoices = { _, _ in Issue.record("there is nothing to share") }
        home.window.perform(.share)
        await home.wait("it says so") { home.window.window?.attachedSheet != nil }
        #expect(left.isEmpty)
    }

    /// A right-click on a row that is not selected shares that row; on a selected one, all of them.
    @Test func theMenuOfARowHasIt() async throws {
        let (home, page) = try await open()
        page.table.table.selectRowIndexes([1, 2], byExtendingSelection: false)
        for (row, count) in [(1, 2), (4, 1)] {
            for _ in 0..<2 {
                let menu = try #require(page.table.menu(forRow: row))
                #expect(menu.items.filter { $0.title == "Share…" }.count == 1)
                let item = try #require(menu.items.last)
                let request = try #require(item.representedObject as? ShareRequest)
                #expect(try await request.offer.read { _ in }.lines.count == count)
                #expect(home.window.validateUserInterfaceItem(item))
            }
        }
        // Where there is nothing of a page to share, as in a Settings pane, there is no such item.
        let bench = Bench { $0.rowMenu = { _ in NSMenu() } }
        bench.table.setRows(Entry.many(0..<2))
        #expect(bench.rightClick(0)?.items.isEmpty == true)
    }

    @Test func itIsInTheToolbarsSetAndNotInItsUsualItems() async throws {
        let (home, _) = try await open()
        let toolbar = try #require(home.window.window?.toolbar)
        let id = NSToolbarItem.Identifier("share")
        #expect(home.window.toolbar.toolbarAllowedItemIdentifiers(toolbar).contains(id))
        #expect(!home.window.toolbar.toolbarDefaultItemIdentifiers(toolbar).contains(id))
        let item = home.window.toolbar.toolbar(
            toolbar, itemForItemIdentifier: id, willBeInsertedIntoToolbar: false)
        #expect(item?.label == "Share" && item?.image != nil)
    }

    // MARK: Files in

    @Test func aMainWindowTakesWhatImportNames() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "purser-drop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let board = NSPasteboard(name: .init("drop-test"))
        defer { board.releaseGlobally() }
        for (name, takes) in [
            ("a.csv", true), ("b.QIF", true), ("c.pdf", false), ("d", false),
        ] {
            let url = folder.appending(path: name)
            try Data("x".utf8).write(to: url)
            board.clearContents()
            board.writeObjects([url as NSURL])
            #expect((ImportDrop.namedFile(on: board) != nil) == takes, "\(name)")
        }
    }
}
