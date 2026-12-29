import AppKit
import PurserKit
import Testing

/// A short list among other things on a page: the page scrolls, and not the table.
@MainActor @Suite struct FittedTableTests {
    /// A page that is higher than its window, with a table at its foot.
    private final class Flipped: NSView {
        override var isFlipped: Bool { true }
    }

    private func page(
        rows: Int, header: Bool = true
    ) -> (table: TableController<Entry>, page: NSScrollView, window: NSWindow) {
        let table = TableController(
            name: "fitted.\(UUID().uuidString)", columns: Bench.columns, children: nil,
            fitted: true, defaults: MemoryDefaults())
        if !header { table.table.headerView = nil }
        table.setRows(Entry.many(0..<rows))
        let page = NSScrollView(frame: NSRect(x: 0, y: 0, width: 500, height: 300))
        let content = Flipped(frame: NSRect(x: 0, y: 0, width: 500, height: 1000))
        table.view.frame = NSRect(x: 0, y: 700, width: 500, height: table.fittedHeight)
        content.addSubview(table.view)
        page.documentView = content
        let window = NSWindow(
            contentRect: page.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = page
        window.layoutIfNeeded()
        return (table, page, window)
    }

    @Test func itIsAsTallAsItsRows() {
        let bare = page(rows: 8, header: false).table
        #expect(bare.fittedHeight == CGFloat(192))
        bare.linesPerRow = 2
        #expect(bare.fittedHeight == CGFloat(304))
        let (table, _, _) = page(rows: 8)
        let header = table.table.headerView?.frame.height ?? 0
        #expect(header > 0 && table.fittedHeight == header + 8 * 24)
        // Every row fits: there is nothing to scroll in it.
        #expect(table.scrollView.contentView.bounds.maxY == table.table.frame.maxY)
        table.setRows([])
        #expect(table.fittedHeight == header)
    }

    @Test func itsColumnsFollowItsWidth() {
        let (table, _, window) = page(rows: 3)
        func used() -> CGFloat {
            table.table.tableColumns.filter { !$0.isHidden }.last.map {
                table.table.rect(ofColumn: table.table.column(withIdentifier: $0.identifier)).maxX
            } ?? 0
        }
        #expect(abs(used() - 500) < 20)
        table.view.setFrameSize(NSSize(width: 360, height: table.view.frame.height))
        window.layoutIfNeeded()
        table.view.layoutSubtreeIfNeeded()
        #expect(used() <= 361 && used() > 330)
    }

    @Test func aRowOutOfSightScrollsThePage() {
        let (table, page, window) = page(rows: 8)
        #expect(page.contentView.bounds.minY == 0)
        window.makeFirstResponder(table.table)
        table.select("t5", scroll: true)
        let row = page.documentView!.convert(table.table.rect(ofRow: 5), from: table.table)
        #expect(page.documentVisibleRect.contains(row))
    }
}
