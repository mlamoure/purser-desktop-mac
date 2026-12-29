import AppKit
import Testing

@testable import PurserKit

/// An inert copy says so in every window, and offers no sync. No window is put on the screen.
@MainActor @Suite(.serialized) struct InertBannerTests {
    private static let words = "This copy is inert: no bank syncs and no outbound calls"

    private func session(_ scene: SyntheticScene? = nil) async -> AppSession {
        let session = AppSession(
            connect: ConnectFlow(store: MemoryStore(), openURL: { _ in }),
            synthetic: SyntheticBackend(rows: 20, scene: scene))
        session.start()
        #expect(
            await happens {
                session.person != nil && session.sync?.hasReadConnections == true
            })
        return session
    }

    private func texts(_ view: NSView) -> [String] {
        if view.isHidden { return [] }
        return ((view as? NSTextField).map { [$0.stringValue] } ?? [])
            + view.subviews.flatMap(texts)
    }

    @Test func everyMainWindowSaysItAndSyncNowGivesItAsTheReason() async throws {
        let session = await session(.inert)
        let windows = MainWindows(session: session, start: nil)
        for route in [Route.overview, .accounts] {
            let window = MainWindowController(
                session: session, windows: windows, state: WindowState(route))
            #expect(!window.inertBar.isHidden && texts(window.inertBar.view) == [Self.words])
            #expect(!window.canPerform(.syncAllAccounts))
            #expect(window.commandStatus(.syncAllAccounts)?.reason == Self.words)
            // Going to another page leaves it where it is.
            window.go(.bills)
            #expect(!window.inertBar.isHidden)
        }
    }

    @Test func itComesWithTheReadAndAnotherServerHasNone() async throws {
        let copy = AppSession(
            connect: ConnectFlow(store: MemoryStore(), openURL: { _ in }),
            synthetic: SyntheticBackend(rows: 20, scene: .inert))
        let window = MainWindowController(
            session: copy, windows: MainWindows(session: copy, start: nil),
            state: WindowState(.overview))
        #expect(window.inertBar.isHidden && window.inertBar.view.isHidden)
        copy.start()
        #expect(await happens { !window.inertBar.isHidden })

        let usual = await session()
        let other = MainWindowController(
            session: usual, windows: MainWindows(session: usual, start: nil),
            state: WindowState(.overview))
        #expect(other.inertBar.isHidden && other.canPerform(.syncAllAccounts))
    }

    /// On one line where there is room, and never cut off where there is not.
    @Test func itsWordsTakeTheRoomThereIs() async throws {
        func height(_ view: NSView, at width: CGFloat) throws -> CGFloat {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: width, height: 300), styleMask: [.titled],
                backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            let content = try #require(window.contentView)
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                view.topAnchor.constraint(equalTo: content.topAnchor),
            ])
            for _ in 0..<3 { window.layoutIfNeeded() }
            let line = try #require(lines(view).first { $0.stringValue == Self.words })
            #expect(line.frame.height >= line.intrinsicContentSize.height)
            view.removeFromSuperview()
            return line.frame.height
        }
        func lines(_ view: NSView) -> [NSTextField] {
            ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(lines)
        }
        let wide = try height(InertBanner(), at: 900)
        #expect(wide < 24)
        #expect(try height(InertBanner(), at: 260) >= wide * 2)
        let foot = SidebarFoot()
        foot.loadViewIfNeeded()
        foot.show(SidebarModel(await session(.inert)))
        #expect(try height(foot.view, at: 220) > 24)
    }

    @Test func theSidebarSettingsAndImportSayItToo() async throws {
        let copy = await session(.inert)
        let foot = SidebarFoot()
        foot.loadViewIfNeeded()
        foot.show(SidebarModel(copy))
        #expect(texts(foot.view).contains(Self.words))
        let usual = await session()
        #expect(SidebarModel(usual) != SidebarModel(copy))
        foot.show(SidebarModel(usual))
        #expect(!texts(foot.view).contains(Self.words))

        #expect(!SettingsWindowController(session: copy).inertBar.isHidden)
        #expect(SettingsWindowController(session: usual).inertBar.isHidden)
        #expect(!ImportWindowController(session: copy).inertBar.isHidden)
        #expect(ImportWindowController(session: usual).inertBar.isHidden)
    }
}
