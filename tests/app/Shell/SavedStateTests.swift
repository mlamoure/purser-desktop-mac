import AppKit
import Testing

@testable import PurserKit

/// What reaches the disk: ids and layout. No page writes a payee, an amount, a name, or what a
/// person searched for.
@MainActor @Suite struct SavedStateTests {
    private final class Window: Navigator {
        func go(_ route: Route) {}
        func openInNewWindow(_ route: Route) {}
        func openInNewTab(_ route: Route) {}
        func search(for text: String) {}
        func pageChanged() {}
    }

    /// Every text in the JSON, and in the JSON that is packed in it.
    private func texts(_ data: Data) -> [String] {
        guard let value = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        else { return [] }
        return texts(value)
    }

    private func texts(_ value: Any) -> [String] {
        switch value {
        case let text as String:
            let packed = Data(base64Encoded: text).map(texts) ?? []
            return packed.isEmpty ? [text] : packed
        case let list as [Any]: return list.flatMap(texts)
        case let parts as [String: Any]: return parts.flatMap { [$0] + texts($1) }
        default: return []
        }
    }

    private static let investments: [Route] = [
        .investments, .holding(account: InvestmentsHarness.plan, symbol: "EXTM"),
        .account(InvestmentsHarness.ira, transaction: nil),
    ]

    @Test(arguments: [SyntheticScene?.none, .investments])
    func noPageSavesWhatIsPersonal(_ scene: SyntheticScene?) async throws {
        let session = AppSession(
            connect: ConnectFlow(store: MemoryStore(), openURL: { _ in }),
            synthetic: SyntheticBackend(rows: 60, scene: scene), preferences: MemoryDefaults())
        session.start()
        #expect(
            await happens {
                session.today != nil && session.person != nil && !session.accounts.isEmpty
            })
        let checking = try #require(
            session.accounts.first { $0.type == "checking" }
                ?? session.accounts.first)
        let routes =
            scene == .investments
            ? Self.investments : Route.pages + [.account(checking.id, transaction: nil)]
        let navigator = Window()
        var personal = Set(session.accounts.map(\.name))
        personal.formUnion(session.accounts.compactMap(\.balance).map { "\($0)" })
        let numbers = try Regex(#"\d+\.\d\d\b"#)

        for route in routes {
            let context = PageContext(session: session, navigator: navigator)
            let page = try #require(PageRegistry.pages[route.kind]).init(
                route: route, context: context)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled],
                backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentViewController = page
            window.setContentSize(NSSize(width: 1000, height: 700))
            page.viewWillAppear()
            page.viewDidAppear()
            page.search("harbor cafe")
            page.search("")
            func outlines(_ view: NSView) -> [NSTableView] {
                [(view as? NSTableView)].compactMap(\.self) + view.subviews.flatMap(outlines)
            }
            let hasRows = await happens {
                window.layoutIfNeeded()
                return outlines(page.view).contains { $0.numberOfRows > 1 }
            }
            #expect(hasRows, "\(route)")
            for table in outlines(page.view) {
                // Every row, with what is on screen in it, is what must not be written.
                table.selectAll(nil)
                for row in 0..<min(table.numberOfRows, 25) {
                    for cell in (0..<table.numberOfColumns).compactMap({
                        table.view(atColumn: $0, row: row, makeIfNecessary: true) as? TableCellView
                    }) {
                        if cell.text.count > 5 { personal.insert(cell.text) }
                    }
                }
            }
            page.search("harbor cafe")
            let saved = texts(try #require(page.saveState(), "\(route)"))
            #expect(!saved.isEmpty)
            for text in saved {
                #expect(!personal.contains(text), "\(route) saves \(text)")
                #expect(!text.contains("harbor"), "\(route) saves the search")
                #expect(text.firstMatch(of: numbers) == nil, "\(route) saves \(text)")
            }
            window.close()
        }
    }
}
