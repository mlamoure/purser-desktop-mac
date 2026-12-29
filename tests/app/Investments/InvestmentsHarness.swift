import AppKit
import Testing

@testable import PurserKit

/// The investments' pages in windows that are never put on the screen.
@MainActor final class InvestmentsHarness: Navigator {
    static let plan = "f5298bac-ca6f-57fd-9a0f-419bfaf720c4"
    static let ira = "a62d0317-d355-59f4-9e02-d487379206bd"
    static let stock = "9e82a772-54db-42bd-ad0d-02cd884ed40d"

    let session: AppSession
    var went: [Route] = []
    var tabs: [Route] = []
    var searched: [String] = []
    /// Kept for the whole test: a page without its window does nothing it is told.
    private var windows: [NSWindow] = []

    func go(_ route: Route) { went.append(route) }
    func openInNewWindow(_ route: Route) {}
    func openInNewTab(_ route: Route) { tabs.append(route) }
    func search(for text: String) { searched.append(text) }
    func pageChanged() {}

    init(scene: SyntheticScene = .investments) async throws {
        session = AppSession(
            connect: ConnectFlow(store: MemoryStore(), openURL: { _ in }),
            synthetic: SyntheticBackend(rows: 50, scene: scene), preferences: MemoryDefaults())
        session.start()
        await wait("the session") { session.today != nil && session.person != nil }
    }

    func wait(
        _ what: Comment, sourceLocation: SourceLocation = #_sourceLocation,
        until isTrue: () -> Bool
    ) async {
        for _ in 0..<500 where !isTrue() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(isTrue(), what, sourceLocation: sourceLocation)
    }

    func open<P: Page>(
        _ type: P.Type, _ route: Route, state: Data? = nil,
        size: NSSize = NSSize(width: 1000, height: 760)
    ) -> P {
        let page = P(route: route, context: PageContext(session: session, navigator: self))
        if let state { page.restoreState(state) }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = page
        windows.append(window)
        window.setContentSize(size)
        window.layoutIfNeeded()
        return page
    }

    /// Every line of an outline or a table, as it stands.
    func names(_ table: HoldingsController.Table) -> [String] {
        (0..<table.table.numberOfRows).compactMap { table.row(atTableRow: $0)?.name }
    }

    /// The figures that do not fit their cells. The first column is words, which may be cut.
    func cutFigures(in table: NSTableView) -> [String] {
        table.layoutSubtreeIfNeeded()
        var cut: [String] = []
        for column in 1..<table.numberOfColumns where !table.tableColumns[column].isHidden {
            for row in 0..<table.numberOfRows {
                guard
                    let cell = table.view(atColumn: column, row: row, makeIfNecessary: true)
                        as? TableCellView
                else { continue }
                cell.layoutSubtreeIfNeeded()
                for label in cell.subviews.compactMap({ $0 as? TableLabel })
                where !label.isHidden && label.frame.width < label.intrinsicContentSize.width {
                    cut.append(label.string)
                }
            }
        }
        return cut
    }

    /// The cells that do not stand in their column.
    func strayCells(in table: NSTableView) -> [String] {
        table.layoutSubtreeIfNeeded()
        var stray: [String] = []
        for column in 0..<table.numberOfColumns where !table.tableColumns[column].isHidden {
            for row in 0..<table.numberOfRows {
                guard let cell = table.view(atColumn: column, row: row, makeIfNecessary: false)
                else { continue }
                let at = cell.convert(cell.bounds, to: table)
                let place = table.frameOfCell(atColumn: column, row: row)
                if abs(at.maxX - place.maxX) > 1 {
                    stray.append(
                        "\(row).\(column) \(at.minX)-\(at.maxX) in \(place.minX)-\(place.maxX)")
                }
            }
        }
        return stray
    }
}
