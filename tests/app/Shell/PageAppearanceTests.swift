import AppKit
import SwiftUI
import Testing

@testable import PurserKit

/// What the content area does for the toolbar when the Mac turns dark or light.
@MainActor @Suite struct PageAppearanceTests {
    /// How far the page was scrolled at each step.
    private final class Steps: NSObject {
        var places: [CGFloat] = []

        @objc func moved(_ note: Notification) {
            places.append((note.object as? NSView)?.bounds.minY ?? -1)
        }
    }

    private func steps(from start: CGFloat) async throws -> [CGFloat] {
        let content = ContentController(reportLine: ReportProgressLine())
        // Never on the screen. A view outside a window is not told of its appearance.
        let window = NSWindow(contentViewController: content)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 800, height: 600))
        content.show(
            NSHostingController(
                rootView: ScrollView { Color.clear.frame(width: 700, height: 3_000) }))
        window.appearance = NSAppearance(named: .aqua)
        content.view.layoutSubtreeIfNeeded()
        func scroll(in view: NSView) -> NSScrollView? {
            view as? NSScrollView ?? view.subviews.lazy.compactMap(scroll).first
        }
        let clip = try #require(scroll(in: content.view)?.contentView)
        // The first appearance is a change too.
        try await Task.sleep(for: .seconds(2))
        clip.scroll(to: NSPoint(x: 0, y: start))
        clip.postsBoundsChangedNotifications = true
        let steps = Steps()
        NotificationCenter.default.addObserver(
            steps, selector: #selector(Steps.moved), name: NSView.boundsDidChangeNotification,
            object: clip)
        window.appearance = NSAppearance(named: .darkAqua)
        try await Task.sleep(for: .milliseconds(2_500))
        #expect(clip.bounds.minY == start)
        return steps.places
    }

    /// macOS 26 gives the toolbar its new look only once the page scrolls.
    @Test func aPageAtItsTopScrollsAPointAndBack() async throws {
        let places = try await steps(from: 0)
        #expect(places == [1, 0])
    }

    @Test func aPageThatIsScrolledStaysThere() async throws {
        let places = try await steps(from: 200)
        #expect(places.isEmpty)
    }

    /// The scroll reaches the toolbar over a bar only while the bar's edge is soft.
    @Test func aBarUnderTheToolbarIsSoftOnlyForTheScroll() async throws {
        guard #available(macOS 26.1, *) else { return }
        let content = ContentController(reportLine: ReportProgressLine())
        let bar = InertBar()
        let split = MainSplitController(
            sidebar: NSViewController(), foot: SearchScopeBar(), content: content, top: [bar],
            agent: NSViewController())
        let window = NSWindow(contentViewController: split)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 1_000, height: 600))
        content.show(
            NSHostingController(
                rootView: ScrollView { Color.clear.frame(width: 500, height: 3_000) }))
        window.appearance = NSAppearance(named: .aqua)
        content.view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .seconds(2))
        #expect(bar.preferredScrollEdgeEffectStyle === NSScrollEdgeEffectStyle.automatic)
        window.appearance = NSAppearance(named: .darkAqua)
        content.view.layoutSubtreeIfNeeded()
        #expect(
            await happens { bar.preferredScrollEdgeEffectStyle === NSScrollEdgeEffectStyle.soft })
        #expect(
            await happens {
                bar.preferredScrollEdgeEffectStyle === NSScrollEdgeEffectStyle.automatic
            })
    }
}
